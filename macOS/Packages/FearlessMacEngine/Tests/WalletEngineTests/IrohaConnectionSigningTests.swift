import CryptoKit
import WalletCore
import XCTest
@testable import WalletEngine

final class IrohaConnectionSigningTests: XCTestCase {
    private let words = Array(repeating: "abandon", count: 11) + ["about"]

    private func challenge(sessionBytes: Int = 32) -> IrohaConnectionChallenge {
        let field = Data(repeating: 1, count: 32)
        return IrohaConnectionChallenge(networkID: field, constraintsHash: field,
            sessionID: Data(repeating: 2, count: sessionBytes), appPublicKey: field, walletPublicKey: field,
            permissionsHash: field, relayHash: field)
    }

    func testPhraseWalletProvesControlOfUniversalTairaAccountAfterApproval() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = WalletEngineConfiguration(storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared)
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        let signer = try XCTUnwrap(services.irohaConnect)
        let password = "Example-Connect-Password"
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .standard))
        let challenge = challenge()
        do {
            _ = try await signer.approveConnection(walletID: wallet.id, approval: .password("incorrect"), challenge: challenge)
            XCTFail("An incorrect password approved the account")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }

        let proof = try await signer.approveConnection(walletID: wallet.id, approval: .password(password), challenge: challenge)
        // Universal Wallet V2, import12 fixture. Confirm that the proof binds the address and session.
        XCTAssertEqual(proof.accountID, "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y")
        XCTAssertEqual(proof.publicKey.map { String(format: "%02x", $0) }.joined(),
                       "8dea60946dd00558e61254c7aadeccabd1e39d5b9a12a45b678e22209f19426f")
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: proof.publicKey)
        XCTAssertTrue(publicKey.isValidSignature(proof.signature, for: try challenge.preimage(accountID: proof.accountID)))
        XCTAssertFalse(publicKey.isValidSignature(proof.signature, for: try challenge.preimage(accountID: "other")))
        let rawWallet = try await services.wallets.addWallet(name: "Raw key", source: .seed(
            hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard
        ))
        do {
            _ = try await signer.approveConnection(walletID: rawWallet.id, approval: .password(password), challenge: challenge)
            XCTFail("Approved a wallet that cannot derive an Iroha account")
        } catch { XCTAssertEqual(error as? IrohaConnectionApprovalError, .requiresRecoveryPhrase) }

        await services.vault.lock()
        do {
            _ = try await signer.approveConnection(walletID: wallet.id, approval: .password(password), challenge: challenge)
            XCTFail("A locked vault approved the account")
        } catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }

    func testPassphraseChoosesTheSameUniversalRootForExistingWallets() throws {
        let options = DerivationOptions(substrateDerivationPath: "///TREZOR", evmDerivationPath: "m///other")
        let fallback = DerivationOptions(evmDerivationPath: DerivationOptions.defaultEVMPath + "///TREZOR")
        func account(_ options: DerivationOptions) throws -> String {
            let restored = try WalletKeys.importSource(.mnemonic(words: words, options: options))
            return try XCTUnwrap(restored.secret).proveIrohaConnection(challenge()).accountID
        }
        XCTAssertEqual(try account(options), try account(fallback))
        XCTAssertNotEqual(try account(options), try account(.standard))
        XCTAssertThrowsError(try challenge(sessionBytes: 31).preimage(accountID: "test"))
        XCTAssertThrowsError(try challenge().preimage(accountID: ""))
    }
}
