import CryptoKit
import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

final class TonWebsiteIdentityTests: XCTestCase {
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let raw = "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861"

    func testUniversalAccountAndIndependentlyEncodedProof() throws {
        let source = WalletImportSource.mnemonic(words: words, options: .standard)
        let identity = try TonWebsiteIdentity(secret: XCTUnwrap(WalletKeys.importSource(source).secret))
        XCTAssertEqual(identity.account.rawAddress, raw)
        XCTAssertEqual(identity.account.publicKey, "3b5dd9de5a5a4f6b17ecec17135772bea6b132ecaa9413d930aa0dcc75d29fa6")
        XCTAssertEqual(identity.account.displayAddress, "UQDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYUCc")
        // Corresponding test-only friendly address from @ton/core for the same V4R2 StateInit.
        XCTAssertEqual(identity.account.displayAddress(on: .testnet), "0QDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYfsW")
        XCTAssertEqual(identity.account.displayAddress(on: .mainnet), identity.account.displayAddress)
        let signature = try identity.signProof(address: raw, domain: "example.org", payload: "nonce123", timestamp: 1_800_000_000)
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(Data(base64Encoded: "O13Z3lpaT2sX7OwXE1dyvqaxMuyqlBPZMKoNzHXSn6Y=")))
        // SHA256 of the double-prefixed message, encoded independently with Python struct.pack.
        let digest = try XCTUnwrap(Data(base64Encoded: "1GsZ34C5aMVFP2jzhgz64WcU9YV9ahbzR/scq8limqo="))
        XCTAssertTrue(publicKey.isValidSignature(signature, for: digest))
        XCTAssertThrowsError(try identity.signProof(address: "other", domain: "example.org", payload: "nonce", timestamp: 1))
        let options = DerivationOptions(substrateDerivationPath: "///TREZOR")
        let withPassword = try XCTUnwrap(WalletKeys.importSource(.mnemonic(words: words, options: options)).secret)
        XCTAssertEqual(try TonWebsiteIdentity(secret: withPassword).account.displayAddress, "UQB3_n4hrlYLTu14vZ5Lq-7Mwjbr9b1R1nShGKGi4gpW-fk5")
    }

    func testExistingWalletConnectsAfterUnlockAndProofRequiresFreshApproval() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = WalletEngineConfiguration(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: .shared)
        let password = "TON-Example-Test-Only-2026"
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Phrase", source: .mnemonic(words: words, options: .standard))
        let signer = try XCTUnwrap(services.tonAccounts)
        let account = try await signer.tonAccount(for: wallet.id)
        XCTAssertEqual(account.rawAddress, raw)
        do {
            _ = try await signer.signTonProof(walletID: wallet.id, address: raw, domain: "example.org", payload: "nonce", timestamp: 123, approval: .password("invalid"))
            XCTFail("Signed without authentication")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        await services.vault.lock()
        do { _ = try await signer.tonAccount(for: wallet.id); XCTFail("Read a locked wallet") }
        catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
        try await services.vault.unlock(.password(password))
        let reopened = try await signer.tonAccount(for: wallet.id)
        XCTAssertEqual(reopened.rawAddress, account.rawAddress)
        for identity in [account, reopened] {
            let boc = try XCTUnwrap(Data(base64Encoded: identity.stateInit))
            let root = try XCTUnwrap(Cell.fromBoc(src: boc).first)
            XCTAssertEqual(root.hash(), try TonSwift.Address.parse(raw).hash)
        }
        let signature = try await signer.signTonProof(walletID: wallet.id, address: raw, domain: "example.org", payload: "nonce", timestamp: 123, approval: .password(password))
        XCTAssertEqual(signature.count, 64)
        let seedWallet = try await services.wallets.addWallet(name: "Raw key", source: .seed(hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard))
        do { _ = try await signer.tonAccount(for: seedWallet.id); XCTFail("Used another chain’s key") }
        catch { XCTAssertEqual(error as? WalletError, .unsupportedChain) }
    }
}
