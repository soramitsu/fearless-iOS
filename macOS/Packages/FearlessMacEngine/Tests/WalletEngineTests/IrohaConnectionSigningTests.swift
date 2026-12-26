import CryptoKit
import IrohaCrypto
import WalletCore
import XCTest
@testable import WalletEngine

final class IrohaConnectionSigningTests: XCTestCase {
    private let words = Array(repeating: "abandon", count: 11) + ["about"]

    private func challenge(network: IrohaConnectNetwork = .taira, sessionBytes: Int = 32) -> IrohaConnectionChallenge {
        let field = Data(repeating: 1, count: 32)
        let networkID = Data(repeating: network == .minamoto ? 3 : 4, count: 32)
        // X25519 keys on data model 4; an ML-KEM-768 key and ciphertext on data model 5.
        let share = { Data(repeating: 1, count: network.dataModelVersion == 5 ? $0 : 32) }
        return IrohaConnectionChallenge(network: network, networkID: networkID, constraintsHash: field,
            sessionID: Data(repeating: 2, count: sessionBytes), appPublicKey: share(1184), walletShare: share(1088),
            permissionsHash: field, relayHash: field)
    }

    func testPhraseWalletProvesControlOfEachNetworksAccountAfterApproval() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = WalletEngineConfiguration(storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared)
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        let signer = try XCTUnwrap(services.irohaConnect)
        let password = "Example-Connect-Password"
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .standard))
        let taira = challenge(network: .taira)
        do {
            _ = try await signer.approveConnection(walletID: wallet.id, approval: .password("incorrect"), challenge: taira)
            XCTFail("An incorrect password approved the account")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }

        let proof = try await signer.approveConnection(walletID: wallet.id, approval: .password(password), challenge: taira)
        // Universal Wallet V2, import12 fixture. Confirm that the proof binds the address and session.
        XCTAssertEqual(proof.accountID, "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y")
        XCTAssertEqual(proof.publicKey.map { String(format: "%02x", $0) }.joined(),
                       "8dea60946dd00558e61254c7aadeccabd1e39d5b9a12a45b678e22209f19426f")
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: proof.publicKey)
        XCTAssertTrue(publicKey.isValidSignature(proof.signature, for: try taira.preimage(accountID: proof.accountID, publicKey: proof.publicKey)))
        XCTAssertFalse(publicKey.isValidSignature(proof.signature, for: try taira.preimage(accountID: "other", publicKey: proof.publicKey)))
        // Only the proof on data model 5 also names the key, which the address there does not hold.
        XCTAssertEqual(publicKey.isValidSignature(proof.signature, for: try taira.preimage(
            accountID: proof.accountID, publicKey: Data(repeating: 7, count: 32))), IrohaConnectNetwork.taira.dataModelVersion != 5)
        let minamoto = challenge(network: .minamoto)
        let mainnetProof = try await signer.approveConnection(walletID: wallet.id, approval: .password(password), challenge: minamoto)
        XCTAssertEqual(mainnetProof.accountID, "sorauﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y")
        XCTAssertEqual(mainnetProof.publicKey, proof.publicKey)
        XCTAssertTrue(publicKey.isValidSignature(mainnetProof.signature, for: try minamoto.preimage(accountID: mainnetProof.accountID, publicKey: proof.publicKey)))
        XCTAssertFalse(publicKey.isValidSignature(mainnetProof.signature, for: try taira.preimage(accountID: mainnetProof.accountID, publicKey: proof.publicKey)))
        XCTAssertFalse(publicKey.isValidSignature(proof.signature, for: try minamoto.preimage(accountID: proof.accountID, publicKey: proof.publicKey)))

        let rawWallet = try await services.wallets.addWallet(name: "Raw key", source: .seed(
            hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard
        ))
        do {
            _ = try await signer.approveConnection(walletID: rawWallet.id, approval: .password(password), challenge: taira)
            XCTFail("Approved a wallet that cannot derive an Iroha account")
        } catch { XCTAssertEqual(error as? IrohaConnectionApprovalError, .requiresRecoveryPhrase) }

        await services.vault.lock()
        do {
            _ = try await signer.approveConnection(walletID: wallet.id, approval: .password(password), challenge: taira)
            XCTFail("A locked vault approved the account")
        } catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }

    func testSwapRequiresFreshVaultApprovalAndTheReviewedWallet() async throws {
        struct Vector: Decodable { let payload, publicKey: Data; let accountID: String; let created: UInt64 }
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = packages.appendingPathComponent("FearlessMacConnect/Tests/IrohaConnectTests/Fixtures/route-swap.json")
        let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
        let hash: (Data) throws -> Data = { bytes in
            var digest = try (bytes as NSData).blake2b(32)
            digest[31] |= 1
            return digest
        }

        // Renew only the public fixture's creation time so that the production vault checks real expiry.
        var payload = vector.payload
        let original = withUnsafeBytes(of: vector.created.littleEndian) { Data($0) }
        let range = try XCTUnwrap(payload.range(of: original))
        let millis = UInt64(Date().timeIntervalSince1970 * 1000)
        payload.replaceSubrange(range, with: withUnsafeBytes(of: millis.littleEndian) { Data($0) })
        let transaction = try IrohaReviewedTransaction(payload: payload, network: .taira,
                                                     networkID: vector.payload.subdata(in: 6..<38), publicKey: vector.publicKey,
                                                     account: vector.accountID, irohaHash: hash)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = WalletEngineConfiguration(storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared)
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        let signer = try XCTUnwrap(services.irohaConnect)
        let password = "Example-Connect-Password"
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .standard))
        let second = try await services.wallets.addWallet(name: "Other fixture",
            source: .mnemonic(words: words, options: DerivationOptions(substrateDerivationPath: "///another-fixture")))
        do {
            _ = try await signer.signTransaction(walletID: wallet.id, approval: .password("incorrect"), transaction: transaction)
            XCTFail("Incorrect approval signed a transaction")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        do {
            _ = try await signer.signTransaction(walletID: second.id, approval: .password(password), transaction: transaction)
            XCTFail("A different wallet signed the reviewed authority")
        } catch { XCTAssertEqual(error as? IrohaTransactionReviewError, .accountMismatch) }
        let signature = try await signer.signTransaction(walletID: wallet.id, approval: .password(password), transaction: transaction)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: vector.publicKey)
        XCTAssertTrue(try key.isValidSignature(signature, for: hash(payload)))
        XCTAssertFalse(key.isValidSignature(signature, for: payload))
        await services.vault.lock()
        do {
            _ = try await signer.signTransaction(walletID: wallet.id, approval: .password(password), transaction: transaction)
            XCTFail("A locked wallet signed a transaction")
        } catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }

    private struct TransferVector: Decodable {
        let payload, publicKey: Data
        let network, from, to, asset, amount: String
        let created: UInt64
    }

    /// Transfers that the wallet of these words can sign now, with the bytes they had when they were recorded.
    private func transfers() throws -> [(vector: TransferVector, transaction: IrohaReviewedTransaction)] {
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = packages.appendingPathComponent("FearlessMacConnect/Tests/IrohaConnectTests/Fixtures/asset-transfers.json")
        return try JSONDecoder().decode([TransferVector].self, from: Data(contentsOf: file)).map { vector in
            let network: IrohaConnectNetwork = vector.network == "taira" ? .taira : .minamoto
            let oldTime = withUnsafeBytes(of: vector.created.littleEndian) { Data($0) }
            let now = UInt64(Date().timeIntervalSince1970 * 1000)
            var payload = vector.payload
            let range = try XCTUnwrap(payload.range(of: oldTime))
            payload.replaceSubrange(range, with: withUnsafeBytes(of: now.littleEndian) { Data($0) })
            return try (vector, IrohaReviewedTransaction(payload: payload, network: network,
                                                         networkID: payload.subdata(in: 6..<38), publicKey: vector.publicKey,
                                                         account: vector.from, irohaHash: irohaHash))
        }
    }

    private func irohaHash(_ bytes: Data) throws -> Data {
        var digest = try (bytes as NSData).blake2b(32)
        digest[31] |= 1
        return digest
    }

    func testSignsOnlyTheReviewedTransferForItsExactNetwork() throws {
        let wallet = try XCTUnwrap(WalletKeys.importSource(.mnemonic(words: words, options: .standard)).secret)
        for (vector, tx) in try transfers() {
            guard case let .transfer(transfer) = tx.operation else { return XCTFail("Expected a transfer") }
            XCTAssertEqual(transfer.recipient, vector.to)
            XCTAssertEqual(transfer.assetID, vector.asset)
            XCTAssertEqual(transfer.amount, vector.amount)
            let signature = try wallet.signIrohaTransaction(tx)
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: vector.publicKey)
            XCTAssertTrue(try key.isValidSignature(signature, for: irohaHash(tx.payload)))
            XCTAssertFalse(try key.isValidSignature(signature, for: irohaHash(vector.payload)))
        }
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
        let key = Data(repeating: 7, count: 32)
        XCTAssertNoThrow(try challenge().preimage(accountID: "test", publicKey: key))
        XCTAssertThrowsError(try challenge(sessionBytes: 31).preimage(accountID: "test", publicKey: key))
        XCTAssertThrowsError(try challenge().preimage(accountID: "", publicKey: key))
    }
}

extension IrohaConnectionSigningTests {
    func testTheNexusAddressShownBelongsToTheChosenKey() async throws {
        let password = "Example-Connect-Password"
        for algorithm in NexusKeyAlgorithm.allCases where algorithm.available {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = EngineStore(configuration: .init(storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared))
            try await store.initialize(password: password)
            let wallet = try await store.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .init(nexusAlgorithm: algorithm)))
            for network in IrohaConnectNetwork.allCases {
                let address = try await store.address(of: wallet.id, on: network.chainID)
                XCTAssertEqual(NexusKeyAlgorithm.forAddress(address), algorithm, "\(network) \(algorithm)")
                let proof = try? await store.approveConnection(walletID: wallet.id, approval: .password(password),
                                                               challenge: challenge(network: network))
                // The wallet signs for the account it shows, or not at all.
                XCTAssertEqual(proof?.accountID, algorithm == .ed25519 ? address : nil)
                for (_, transaction) in try transfers() where transaction.network == network {
                    XCTAssertEqual(transaction.account == address, algorithm == .ed25519)
                    let signature = try? await store.signTransaction(walletID: wallet.id, approval: .password(password), transaction: transaction)
                    XCTAssertEqual(signature != nil, transaction.account == address, "\(network) \(algorithm)")
                }
            }
        }
    }

    func testNexusKeyChoiceSurvivesVaultAndFileRestore() throws {
        let vectors: [(NexusKeyAlgorithm, String)] = [
            (.ed25519, "029dd94ebe582974c333651340fc3979dde8acfc693893b54a5d7634b91de2e0"),
            (.secp256k1, "b704d877b6fbd82aa359b8c8a475415c3dbd97b5f9cd202cb97b795554fb5073"),
            (.mlDSA65, "fed18e26c4466d2c0a967cffa4bac592b2c44f50608687f708c872c19ea48ffb"),
            (.mlDSA87, "3ff576586bed51cba27091afa7d999ab5a9a7f1160a34031a22a4e3b124b0e0d")
        ]
        for (algorithm, digest) in vectors where algorithm.available {
            let options = DerivationOptions(nexusAlgorithm: algorithm)
            let source = try WalletKeys.importSource(.mnemonic(words: words, options: options))
            let original = try XCTUnwrap(source.secret)
            let encoded = try JSONEncoder().encode(original)
            let secret = try JSONDecoder().decode(WalletSecret.self, from: encoded)
            let key = try secret.nexusPublicKey()
            XCTAssertEqual(SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined(), digest)
            XCTAssertEqual(try secret.mnemonicBackup().options.nexusAlgorithm, algorithm)
            let backup = try secret.fileMaterial(name: "Fixture")
            let restored = try XCTUnwrap(WalletKeys.importSource(backup.source).secret)
            XCTAssertEqual(try restored.nexusPublicKey(), key)
            for network in IrohaConnectNetwork.allCases {
                let address = try network.accountAddress(publicKey: key)
                XCTAssertEqual(NexusKeyAlgorithm.forAddress(address), algorithm)
                if algorithm != .ed25519 {
                    XCTAssertThrowsError(try secret.proveIrohaConnection(challenge(network: network)))
                    XCTAssertThrowsError(try network.accountID(address: address))
                }
            }
        }
    }
}
