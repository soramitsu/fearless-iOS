import CryptoKit
import Darwin
import FearlessWalletBackup
import Foundation
import IrohaCrypto
import WalletCore
import XCTest
@testable import WalletEngine

final class VaultReviewTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let password = "Fixture-Password-42"
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let publicEVM = "0x0000000000000000000000000000000000000001"

    private var configuration: WalletEngineConfiguration {
        .init(storageDirectory: root, keychainService: root.lastPathComponent, urlSession: .shared)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func legacySecret(_ secret: WalletSecret) throws -> WalletSecret {
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(secret)) as? [String: Any])
        fields.removeValue(forKey: "bitcoinAccount")
        return try JSONDecoder().decode(WalletSecret.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testPreBitcoinEncryptedFileRestoresIntoFreshVaultAndPreservesRecordedAddresses() async throws {
        // The pre-Bitcoin encoder at 1eebf4147 wrote this fixture using the public BIP-39 test vector.
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "pre-bitcoin", withExtension: "fearlessmacbackup"))
        let encrypted = try WalletBackupFile.read(WalletBackupDocument.read(fixture))
        let key = try WalletBackupFile.passphraseSecret("Encrypted backup fixture", salt: encrypted.salt)
        let file = try MacWalletRecoveryFile.decode(encrypted.unlock(credential: Data(), secret: key).payload)
        XCTAssertNil(file.addresses.bitcoin)
        let services = WalletEngineFactory.makeLiveServices(configuration: configuration)
        try await services.vault.initialize(password: password)
        let derived = try await services.wallets.previewAddresses(for: file.material.source)
        XCTAssertEqual(derived.bitcoin, "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu")
        XCTAssertTrue(file.matches(derived))
        for field in [\WalletAddressPreview.substrate, \.evm, \.solana] {
            var changed = derived
            changed[keyPath: field] = nil
            XCTAssertFalse(file.matches(changed))
        }
        let modern = MacWalletRecoveryFile(name: file.name, addresses: derived, material: file.material)
        XCTAssertFalse(modern.matches(file.addresses))
        var changedBitcoin = derived
        changedBitcoin.bitcoin = "incorrect"
        XCTAssertFalse(modern.matches(changedBitcoin))

        let restored = try await services.wallets.addWallet(name: file.name, source: file.material.source)
        XCTAssertEqual(restored.ecosystems, [.substrate, .evm, .solana, .bitcoin, .iroha, .ton])
        // TON and Iroha identities come from the restored phrase. Neither adds a stored key.
        XCTAssertEqual(Set(restored.accounts.map(\.ecosystem)), [.substrate, .evm, .solana, .bitcoin])
        let ton = try await XCTUnwrap(services.tonAccounts).tonAccount(for: restored.id)
        XCTAssertEqual(ton.rawAddress, "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861")
        let taira = try await services.wallets.address(of: restored.id, on: IrohaConnectNetwork.taira.chainID)
        let minamoto = try await services.wallets.address(of: restored.id, on: IrohaConnectNetwork.minamoto.chainID)
        XCTAssertEqual(taira, "testQﾌｹﾛ3ﾁwMﾘJPTﾉyk5ﾗDﾅｴxｳW9RﾐdEDjZyﾇ3ｼﾘﾂLfbﾘijｺcxyヱr8Sc8ﾖnjujf4KGWM1")
        XCTAssertEqual(minamoto, "sorauﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y")
        for account in restored.accounts {
            let address = try WalletKeys.address(account, prefix: account.ecosystem == .substrate ? 0 : nil)
            XCTAssertTrue([file.addresses.substrate, file.addresses.evm, file.addresses.solana, derived.bitcoin].contains(address))
        }
    }

    func testLegacyCostsRawPasswordAndAuthenticatedPathMigration() async throws {
        let files = EngineFiles(directory: root)
        let typed = "Cafe\u{0301}-Fixture-2026"
        let composed = typed.precomposedStringWithCanonicalMapping
        let options = DerivationOptions(substrateCryptoType: .ed25519, substrateDerivationPath: "//hard///fixture")
        let imported = try WalletKeys.importSource(.mnemonic(words: words, options: options))
        let legacyAccounts = imported.accounts.filter { $0.ecosystem != .solana && $0.ecosystem != .bitcoin }.map { account -> WalletAccount in
            var old = account
            old.derivationPath = nil
            return old
        }
        let record = Wallet(name: "Fixture", origin: .mnemonic, accounts: legacyAccounts, isBackedUp: true)
        let encoded = try JSONEncoder().encode(legacySecret(XCTUnwrap(imported.secret)))
        var oldSecret = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let oldKeys = try XCTUnwrap(oldSecret["keys"] as? [[String: Any]])
        oldSecret["keys"] = oldKeys.filter { ($0["ecosystem"] as? String) != "solana" }
        let secrets = try JSONSerialization.data(withJSONObject: [record.id.description: oldSecret])
        for cost in [1 << 15, 1 << 16] {
            let store = EngineStore(configuration: configuration)
            let key = SymmetricKey(size: .bits256)
            var legacy = VaultDocument(salt: Data(repeating: 17, count: 32), wrappedKey: Data(), secrets: Data())
            legacy.version = 1
            legacy.cost = cost
            let rawKey = try IRScryptKeyDeriviation().deriveKey(
                from: Data(typed.utf8), salt: legacy.salt, scryptN: UInt(cost), scryptP: 1, scryptR: 8, length: 32
            )
            legacy.wrappedKey = try XCTUnwrap(AES.GCM.seal(
                key.withUnsafeBytes { Data($0) }, using: SymmetricKey(data: rawKey),
                authenticating: Data("Fearless.key.v1".utf8)
            ).combined)
            legacy.secrets = try XCTUnwrap(AES.GCM.seal(
                secrets, using: key, authenticating: Data("Fearless.wallets.v1".utf8)
            ).combined)
            try files.write(legacy, "vault.json")
            var altered = record
            altered.accounts[0].publicKey[0] ^= 1
            try files.write([altered], "wallets.json")
            do { try await store.unlock(.password(typed)); XCTFail("Migrated a mismatched signing account") }
            catch { guard case WalletError.storage = error else { return XCTFail("Expected legacy integrity error") } }
            try files.write(WalletTransaction(vault: legacy, metadata: nil, wallets: [record]), "wallet-update.json")
            try await store.unlock(.password(typed))
            let upgraded = try XCTUnwrap(files.read(VaultDocument.self, "vault.json"))
            XCTAssertEqual(upgraded.cost, 1 << 17)
            XCTAssertEqual(upgraded.version, 2)
            XCTAssertNotNil(upgraded.metadataTag)
            let restored = try await store.wallet(record.id)
            XCTAssertEqual(restored.accounts, imported.accounts)
            await store.lock()
            try await store.unlock(.password(composed))
            let backup = try await store.exportMnemonic(record.id, approval: .password(typed))
            XCTAssertTrue(backup == MnemonicBackup(words: words, options: options))
        }
    }

    func testAuthenticatedUpgradeAddsBitcoinToOlderPhraseWalletAndSurvivesRelaunch() async throws {
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Phrase", source: .mnemonic(words: words, options: .standard))
        let watch = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: publicEVM))
        var records = [wallet, watch]
        records[0].accounts.removeAll { $0.ecosystem == .bitcoin }
        let activeKey = await store.key
        let key = try XCTUnwrap(activeKey)
        var doc = try await store.document()
        let entries = try await store.secrets(doc, using: key)
        let legacy = try legacySecret(XCTUnwrap(entries[wallet.id.description]))
        doc.secrets = try await store.seal(
            JSONEncoder().encode([wallet.id.description: legacy]), key: key, domain: "Fearless.wallets.v2"
        )
        var damaged = records
        damaged[0].accounts[0].publicKey[0] ^= 1
        try await store.commit(damaged, document: doc, using: key)
        await store.lock()
        do {
            try await store.unlock(.password(password))
            XCTFail("Migrated a mismatched signing account")
        } catch {
            guard case WalletError.storage = error else { return XCTFail("Expected a wallet integrity failure") }
        }

        try await store.commit(records, document: doc, using: key)
        try await store.unlock(.password(password))
        let restored = try await store.wallet(wallet.id)
        XCTAssertEqual(restored, wallet)
        let restoredWatch = try await store.wallet(watch.id)
        XCTAssertEqual(restoredWatch, watch)
        let upgraded = try await store.document()
        await store.lock()
        let reopened = EngineStore(configuration: configuration)
        try await reopened.unlock(.password(password))
        let reopenedDocument = try await reopened.document()
        XCTAssertEqual(reopenedDocument.secrets, upgraded.secrets, "An already upgraded vault needs no rewrite")
        let address = try await reopened.address(of: wallet.id, on: Catalog.bitcoinID)
        XCTAssertEqual(address, "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu")
        let exported = try await reopened.exportMnemonic(wallet.id, approval: .password(password))
        XCTAssertEqual(exported.words, words)
    }

    func testBitcoinApprovalOnlyDerivesChildrenOfTheStoredAccount() async throws {
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        let passphrase = "TREZOR"
        let options = DerivationOptions(
            substrateDerivationPath: "//polkadot///\(passphrase)",
            evmDerivationPath: "m/44'/60'/0'/0/0///ignored-for-bitcoin"
        )
        let source = WalletImportSource.mnemonic(words: words, options: options)
        let wallet = try await store.addWallet(name: "Protected", source: source)
        let descriptor = try await store.bitcoinDescriptor(of: wallet.id)
        let expected = try BitcoinKeyDerivation.deriveAccountDescriptor(
            mnemonic: words.joined(separator: " "), passphrase: passphrase
        )
        XCTAssertEqual(descriptor, expected)
        let preview = try await store.previewAddresses(for: source)
        XCTAssertEqual(preview.bitcoin, try expected.address(change: 0, index: 0))
        let path = try BitcoinKeyDerivation.getReceivePath(index: 5, change: 1)
        do {
            _ = try await store.bitcoinSigningKeys(of: wallet.id, paths: [path], approval: .password("Incorrect"))
            XCTFail("Returned Bitcoin signing keys without authorization")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        let keys = try await store.bitcoinSigningKeys(of: wallet.id, paths: [path], approval: .password(password))
        let key = try XCTUnwrap(keys[path])
        XCTAssertEqual(try BitcoinKeyDerivation.publicKey(fromPrivateKey: key), try descriptor.publicKey(change: 1, index: 5))
        do {
            _ = try await store.bitcoinSigningKeys(
                of: wallet.id, paths: ["m/84'/1'/0'/0/0"], approval: .password(password)
            )
            XCTFail("Returned signing keys from outside the stored Bitcoin account")
        } catch { XCTAssertEqual(error as? WalletError, .invalidSeed) }
    }

    func testNewPasswordsUseNFCAndNewVaultUses131072() async throws {
        let store = EngineStore(configuration: configuration)
        let typed = "New-Cafe\u{0301}-2026"
        try await store.initialize(password: typed)
        let doc = try await store.document()
        XCTAssertEqual(doc.cost, 131_072)
        XCTAssertEqual(doc.parallelism, 1)
        XCTAssertEqual(doc.blockSize, 8)
        await store.lock()
        try await store.unlock(.password(typed.precomposedStringWithCanonicalMapping))
    }

    func testCachedAddressesAndWatchOnlyMetadataAuthentication() async throws {
        let store = EngineStore(configuration: configuration), files = EngineFiles(directory: root)
        let watch = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: publicEVM))
        try await store.initialize(password: password)
        let signing = try await store.addWallet(name: "Signing", source: .mnemonic(words: words, options: .standard))
        await store.lock()
        try await store.unlock(.password(password))
        let dot = try XCTUnwrap(Catalog.networks.first(where: { $0.prefix == 0 })).id
        let eth = try XCTUnwrap(Catalog.networks.first(where: { $0.evmID == 1 })).id
        let expected = try await store.address(of: signing.id, on: dot)
        let saved = try await store.document()
        let original = try XCTUnwrap(files.contents(of: "wallets.json"))
        var damaged = saved
        damaged.secrets[0] ^= 1
        try files.write(damaged, "vault.json")
        var list = try await store.wallets()
        let i = try XCTUnwrap(list.firstIndex { $0.id == watch.id })
        list[i].accounts[0].publicKey = Data(repeating: 2, count: 20)
        try files.write(list, "wallets.json")
        // Public reads must use the authenticated snapshot even if both disk files become unreadable/untrusted.
        let signingAddress = try await store.address(of: signing.id, on: dot)
        let watchAddress = try await store.address(of: watch.id, on: eth)
        XCTAssertEqual(signingAddress, expected)
        XCTAssertEqual(watchAddress, publicEVM)
        try files.write(saved, "vault.json")
        let reopened = EngineStore(configuration: configuration)
        do { try await reopened.unlock(.password(password)); XCTFail("Modified watch-only address accepted") }
        catch { guard case WalletError.storage = error else { return XCTFail("Expected metadata failure") } }
        // Semantically identical JSON still has different authenticated bytes.
        try files.write(original + Data([0x0A]), to: "wallets.json")
        do { try await reopened.unlock(.password(password)); XCTFail("Reformatted metadata accepted") }
        catch { guard case WalletError.storage = error else { return XCTFail("Expected exact-byte MAC failure") } }
        try files.write(original, to: "wallets.json")
        var downgraded = saved
        downgraded.version = 1
        downgraded.metadataTag = nil
        try files.write(downgraded, "vault.json")
        do { try await reopened.unlock(.password(password)); XCTFail("Downgrade bypassed MAC") }
        catch { guard case WalletError.storage = error else { return XCTFail("Expected vault authentication failure") } }
    }

    func testBackupRestoresNonDefaultPathsButPublicMetadataOmitsPasswords() async throws {
        let store = EngineStore(configuration: configuration)
        let options = DerivationOptions(
            substrateCryptoType: .ed25519, substrateDerivationPath: "//polkadot///fixture-sub-password",
            evmDerivationPath: "m/44'/60'/0'/0/3///fixture-evm-password"
        )
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Fixture", source: .mnemonic(words: words, options: options))
        XCTAssertEqual(wallet.account(for: .substrate)?.derivationPath, "//polkadot")
        XCTAssertEqual(wallet.account(for: .evm)?.derivationPath, "m/44'/60'/0'/0/3")
        let noPath = try WalletKeys.importSource(.mnemonic(words: words, options: .init(substrateDerivationPath: "///fixture")))
        XCTAssertNil(noPath.accounts.first(where: { $0.ecosystem == .substrate })?.derivationPath)
        for name in ["wallets.json", "vault.json"] {
            let bytes = try Data(contentsOf: root.appendingPathComponent(name))
            XCTAssertNil(bytes.range(of: Data("fixture-sub-password".utf8)))
            XCTAssertNil(bytes.range(of: Data("fixture-evm-password".utf8)))
        }
        let backup = try await store.exportMnemonic(wallet.id, approval: .password(password))
        XCTAssertTrue(backup == MnemonicBackup(words: words, options: options))
        let recovered = try WalletKeys.importSource(.mnemonic(words: backup.words, options: backup.options))
        XCTAssertEqual(recovered.accounts, wallet.accounts)
    }

    func testWalletFileBackupRequiresFreshApprovalAndImportsInANewVault() async throws {
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        let source = WalletImportSource.mnemonic(words: words, options: .standard)
        let original = try await store.addWallet(name: "Source", source: source)
        let destination = EngineStore(configuration: .init(storageDirectory: root.appendingPathComponent("replacement"),
                                                          keychainService: UUID().uuidString, urlSession: .shared))
        try await destination.initialize(password: "Replacement-Password-42")
        let service: any WalletServicing = store
        let material = try await service.backupMaterial(original.id, approval: .password(password))
        let restored = try await destination.addWallet(name: "Recovered", source: material.source)
        XCTAssertEqual(restored.accounts, original.accounts)
        do {
            _ = try await service.backupMaterial(original.id, approval: .password("Incorrect-password"))
            XCTFail("An unlocked wallet still requires fresh approval to export")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
    }

    func testJSONExportRejectsEmptyAndWeakPasswords() async throws {
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .standard))
        for weak in ["", "password123"] {
            do {
                _ = try await store.exportJSON(wallet.id, ecosystem: .substrate, approval: .password(password), exportPassword: weak)
                XCTFail("Weak export accepted")
            } catch { XCTAssertEqual(error as? WalletError, .passwordTooWeak) }
        }
    }

    func testBackoffClampsPersistedDeadlineOnlyOnce() async throws {
        let store = EngineStore(configuration: configuration), files = EngineFiles(directory: root)
        try await store.initialize(password: password)
        await store.lock()
        var doc = try await store.document()
        doc.retryAfter = .distantFuture
        try files.write(doc, "vault.json")
        let lower = Date().addingTimeInterval(4096)
        var first: Date?
        for _ in 0 ..< 2 {
            do { try await store.verify(.password(password)); XCTFail("Ignored backoff") }
            catch { guard case WalletError.storage = error else { return XCTFail("Expected backoff") } }
            let saved = try XCTUnwrap(files.read(VaultDocument.self, "vault.json")?.retryAfter)
            XCTAssertGreaterThanOrEqual(saved, lower)
            XCTAssertLessThanOrEqual(saved, Date().addingTimeInterval(4096))
            if let first {
                XCTAssertEqual(saved, first)
            }
            first = saved
        }
    }

    func testExistingDirectoryPermissionsAndFullSyncFailureBeforeRename() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let files = EngineFiles(directory: root)
        try files.write(1, "wallet-update.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        let failing = EngineFiles(directory: root, flush: { _, command in
            XCTAssertEqual(command, F_FULLFSYNC)
            return -1
        })
        XCTAssertThrowsError(try failing.write(2, "wallet-update.json"))
        XCTAssertEqual(try files.read(Int.self, "wallet-update.json"), 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["wallet-update.json"])
    }

    func testUnlockRemovesTheVaultCopyThatAnInterruptedWriteLeft() async throws {
        let next = "Next-Fixture-Password-42", files = EngineFiles(directory: root)
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        _ = try await store.addWallet(name: "Fixture", source: .mnemonic(words: words, options: .standard))
        // The app stopped between writing the new file and renaming it. The old password opens this copy.
        let copy = root.appendingPathComponent(".fearless-write-aB3dE9")
        try XCTUnwrap(files.contents(of: "vault.json")).write(to: copy)
        try await store.changePassword(current: password, new: next)
        let reopened = EngineStore(configuration: configuration)
        try await reopened.unlock(.password(next))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["vault.json", "wallets.json"])
    }

    func testSlotOwnershipSurvivesLateWatcherCompletion() async throws {
        let store = EngineStore(configuration: configuration)
        let first = try await store.beginTransfer("fixture")
        await store.endTransfer("fixture", owner: first)
        let second = try await store.beginTransfer("fixture")
        await store.endTransfer("fixture", owner: first)
        do { _ = try await store.beginTransfer("fixture"); XCTFail("Older watcher released newer transfer") }
        catch { guard case let WalletError.transferRejected(reason) = error, reason.contains("node acceptance") else {
            return XCTFail("Expected acceptance-in-progress error")
        } }
        await store.endTransfer("fixture", owner: second)
        _ = try await store.beginTransfer("fixture")
    }
}
