import Foundation
import IrohaCrypto
import RobinHood
import Security
import SoraKeystore
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class WalletBackupMaterialTests: XCTestCase {
    private let phrase = "bottom drive obey lake curtain smoke basket hold race lonely fit walk"
    private let secondPhrase = "legal winner thank year wave sausage worth useful legal winner thank yellow"

    private func finish(_ operation: BaseOperation<MetaAccountModel>) throws -> MetaAccountModel {
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        let wallet = try XCTUnwrap(operation.result).get()
        (operation as? PersistenceBoundKeychainOperation)?.commitKeychainChanges()
        return wallet
    }

    private func fixture(in store: KeystoreProtocol, extraAccount: Bool = false) throws -> MetaAccountModel {
        let factory = MetaAccountOperationFactory(keystore: store)
        let wallet = try finish(factory.newMetaAccountOperation(request: MetaAccountImportMnemonicRequest(
            mnemonic: IRMnemonicCreator().mnemonic(fromList: phrase),
            username: "My accounts", substrateDerivationPath: "//primary",
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum, cryptoType: .sr25519, defaultChainId: nil
        ), isBackuped: false))
        guard extraAccount else { return wallet }
        return try finish(factory.importChainAccountOperation(request: ChainAccountImportMnemonicRequest(
            mnemonic: IRMnemonicCreator().mnemonic(fromList: secondPhrase), username: wallet.name,
            derivationPath: "//savings", cryptoType: .ed25519, isEthereum: false, meta: wallet,
            chainId: ChainAccountRecordsFixture.kusamaChainId
        )))
    }

    private func projection(
        _ wallet: MetaAccountModel, alternatives: [ChainAccountModel] = [], unusable: [UnusableStoredChainAccount] = []
    ) -> MetaAccountSelectionModel {
        MetaAccountSelectionModel(
            identifier: wallet.metaId, wallet: wallet, isSelected: true, order: 0,
            chainAccountRecords: StoredChainAccountRecords(
                active: Array(wallet.chainAccounts), alternatives: alternatives, unusable: unusable
            )
        )
    }

    func testImportRoundTripProvesRootsUniversalAccountsAndIndependentChainSignerUnderFreshID() throws {
        let source = InMemoryKeychain()
        let wallet = try fixture(in: source, extraAccount: true)
        try source.addKey(Data([42]), with: "pincode")
        let bytes = try WalletBackupMaterial.capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        XCTAssertEqual(try WalletBackupMaterial.preview(bytes), wallet)

        let target = InMemoryKeychain()
        let restored = try finish(WalletBackupMaterial.restoreOperation(bytes, keystore: target))
        XCTAssertNotEqual(restored.metaId, wallet.metaId)
        XCTAssertNotNil(UUID(uuidString: restored.metaId))
        XCTAssertEqual(restored.name, wallet.name)
        XCTAssertEqual(restored.chainAccounts, wallet.chainAccounts)
        XCTAssertEqual(restored.substrateAccountId, wallet.substrateAccountId)
        XCTAssertEqual(restored.ethereumAddress, wallet.ethereumAddress)
        XCTAssertTrue(restored.hasBackup)
        let originalProof = ProtectedWalletIdentityCheck().fingerprint(of: wallet, keystore: source)
        XCTAssertTrue(ProtectedWalletIdentityCheck.provesEveryIdentity(originalProof))
        XCTAssertEqual(ProtectedWalletIdentityCheck().fingerprint(of: restored, keystore: target), originalProof)
        for oldTag in ImportKeychainTransaction.secretTags(for: wallet) {
            let newTag = restored.metaId + oldTag.dropFirst(wallet.metaId.count)
            XCTAssertEqual(try? source.fetchKey(for: oldTag), try? target.fetchKey(for: newTag))
            XCTAssertFalse(try target.checkKey(for: oldTag))
        }
        XCTAssertFalse(try target.checkKey(for: "pincode"))
    }

    func testSavedSynchronizableKeychainPassphraseUnlocksAnIndependentFileReader() throws {
        let service = "jp.co.soramitsu.fearlesswallet.tests.file-backup." + UUID().uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: true
        ]
        defer {
            let status = SecItemDelete(query as CFDictionary)
            XCTAssertTrue([errSecSuccess, errSecItemNotFound].contains(status))
        }
        var draft = try WalletBackupFile.Draft()
        let password = "Synthetic test " + UUID().uuidString
        try draft.add(
            kind: .passphrase,
            credential: Data(),
            secret: WalletBackupFile.passphraseSecret(password, salt: draft.salt)
        )
        let plaintext = Data("Synthetic wallet backup".utf8)
        let serialized = try draft.encode(payload: plaintext)
        try WalletBackupPassphraseStore(service: service).save(password, salt: draft.salt)

        let file = try WalletBackupFile.read(serialized)
        let saved = try WalletBackupPassphraseStore(service: service).read(salt: file.salt)
        let derived = try WalletBackupFile.passphraseSecret(saved, salt: file.salt)
        XCTAssertEqual(try file.unlock(credential: Data(), secret: derived).payload, plaintext)
        XCTAssertThrowsError(
            try WalletBackupPassphraseStore(service: service)
                .read(salt: Data(repeating: 0, count: 32))
        )
    }

    func testNativeTONRecoveryRestoresOriginalContractAndSigningKey() throws {
        let source = InMemoryKeychain()
        let fixture = "cluster notice abandon frost gospel boring element situate click mix vague replace " +
            "imitate garment useful crater resource dose tenant theme foam ancient phrase slight"
        let wallet = try finish(LegacyTonAccountImportOperation(
            keystore: source, phrase: fixture, username: "TON", isBackuped: false
        ))
        let bytes = try WalletBackupMaterial.capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        let target = InMemoryKeychain()
        let restored = try finish(WalletBackupMaterial.restoreOperation(bytes, keystore: target))
        let ton = try XCTUnwrap(restored.legacyTonAccount)
        XCTAssertEqual(ton, wallet.legacyTonAccount)
        XCTAssertNoThrow(try ton.signingCredentials(keystore: target, metaId: restored.metaId))
        XCTAssertEqual(try target.fetchKey(for: fearless.KeystoreTagV2.entropyTagForMetaId(restored.metaId)), Data(fixture.utf8))
    }

    func testEVMOnlyWalletRecoversWithoutMnemonic() throws {
        let source = InMemoryKeychain()
        let original = try fixture(in: source)
        let wallet = MetaAccountModel(
            metaId: original.metaId, name: "EVM", substrateAccountId: nil, substrateCryptoType: 0,
            substratePublicKey: nil, ethereumAddress: original.ethereumAddress,
            ethereumPublicKey: original.ethereumPublicKey,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: original.selectedCurrency, networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: false, favouriteChainIds: []
        )
        try source.deleteKey(for: fearless.KeystoreTagV2.entropyTagForMetaId(wallet.metaId))
        let bytes = try WalletBackupMaterial.capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        let target = InMemoryKeychain()
        let restored = try finish(WalletBackupMaterial.restoreOperation(bytes, keystore: target))
        XCTAssertEqual(restored.ethereumAddress, wallet.ethereumAddress)
        XCTAssertNil(restored.substratePublicKey)
        XCTAssertTrue(
            ProtectedWalletIdentityCheck().fingerprint(of: restored, keystore: target)
                .contains("ethereum=verified")
        )
    }

    func testRepeatedExportUsesCurrentBackupMarkerAndDisplayNameForTheSameAccounts() throws {
        let source = InMemoryKeychain()
        let original = try fixture(in: source)
        let stored = original.replacingIsBackuped(true).replacingName("Updated wallet name")
        let bytes = try WalletBackupMaterial.capture(wallet: original, keystore: source) { self.projection(stored) }
        XCTAssertEqual(try WalletBackupMaterial.preview(bytes), stored)
    }

    func testCoreDataSaveFailureRollsBackEveryInstalledKey() throws {
        let source = InMemoryKeychain()
        let wallet = try fixture(in: source)
        let bytes = try WalletBackupMaterial.capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        let target = InMemoryKeychain()
        let operation = try WalletBackupMaterial.restoreOperation(bytes, keystore: target)
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        let provisional = try XCTUnwrap(operation.result).get()
        try operation.rollbackKeychainChanges()
        for tag in ImportKeychainTransaction.secretTags(for: provisional) {
            XCTAssertFalse(try target.checkKey(for: tag))
        }
    }

    func testCaptureRefusesArchivedMissingAndChangingAccounts() throws {
        let source = InMemoryKeychain()
        let wallet = try fixture(in: source, extraAccount: true)
        let independent = try XCTUnwrap(
            wallet.chainAccounts
                .first { $0.chainId == ChainAccountRecordsFixture.kusamaChainId }
        )
        XCTAssertThrowsError(try WalletBackupMaterial.capture(wallet: wallet, keystore: source) {
            self.projection(wallet, alternatives: [independent])
        })
        var reads = 0
        XCTAssertThrowsError(try WalletBackupMaterial.capture(wallet: wallet, keystore: source) {
            reads += 1
            return self.projection(wallet, unusable: reads == 1 ? [] : [.init(chainId: nil, issue: .unreadable)])
        })
        XCTAssertEqual(reads, 2)
        try source.deleteKey(for: fearless.KeystoreTagV2.substrateSecretKeyTagForMetaId(
            wallet.metaId,
            accountId: independent.accountId
        ))
        XCTAssertThrowsError(
            try WalletBackupMaterial
                .capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        )
    }

    func testRejectsUnrelatedSlotBeforeAnyKeychainAccessAndRejectsMissingSigner() throws {
        let source = InMemoryKeychain()
        let wallet = try fixture(in: source)
        let bytes = try WalletBackupMaterial.capture(wallet: wallet, keystore: source) { self.projection(wallet) }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var slots = try XCTUnwrap(json["slots"] as? [String: String])
        json["slots"] = slots.merging(["pincode": Data([7]).base64EncodedString()]) { _, rhs in rhs }
        let outside = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try WalletBackupMaterial.preview(outside))
        XCTAssertThrowsError(try WalletBackupMaterial.restoreOperation(outside, keystore: InMemoryKeychain()))

        slots.removeValue(forKey: "-substrateSecretKey")
        json["slots"] = slots
        let missing = try JSONSerialization.data(withJSONObject: json)
        let restore = try WalletBackupMaterial.restoreOperation(missing, keystore: InMemoryKeychain())
        XCTAssertThrowsError(try finish(restore))
    }
}

@MainActor
final class WalletBackupFileScreenTests: XCTestCase {
    func testKeychainFailureKeepsWalletUnmarkedUntilRetrySucceeds() async throws {
        let salt = try WalletBackupFile.Draft().salt
        let wallet = AccountGenerator.generateMetaAccount()
        let password = "Synthetic backup passphrase"
        var marked = 0
        var saved = 0
        do {
            _ = try await WalletBackupForm.finishExport(wallet: wallet, passphrase: password, salt: salt, savePassphrase: { _, _ in
                throw WalletBackupFileError.keychain
            }, markBackedUp: { _ in marked += 1; return true })
            XCTFail("A failed Keychain write must leave the export incomplete")
        } catch WalletBackupFileError.keychain {}
        XCTAssertEqual(marked, 0)
        _ = try await WalletBackupForm.finishExport(wallet: wallet, passphrase: password, salt: salt, savePassphrase: { value, fileSalt in
            XCTAssertEqual(value, password)
            XCTAssertEqual(fileSalt, salt)
            saved += 1
        }, markBackedUp: { markedWallet in
            XCTAssertEqual(markedWallet.metaId, wallet.metaId)
            XCTAssertEqual(saved, 1)
            marked += 1
            return true
        })
        XCTAssertEqual(marked, 1)
    }

    func testChoosingAnEncryptedFileShowsItsPassphraseRecoveryMethods() throws {
        var draft = try WalletBackupFile.Draft()
        let secret = try WalletBackupFile.passphraseSecret("Synthetic backup fixture", salt: draft.salt)
        try draft.add(kind: .passphrase, credential: Data(), secret: secret)
        let url = try WalletBackupDocument.stage(draft.encode(payload: Data("Fixture".utf8)))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let controller = WalletBackupViewController(onboarding: true)
        let window = try CovJViewFixture.host(UINavigationController(rootViewController: controller))
        defer { window.isHidden = true }
        controller.tableView(controller.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        let picker = try XCTUnwrap(controller.filePicker.active)
        controller.documentPicker(picker, didPickDocumentsAt: [url])
        let table = try XCTUnwrap(controller.tableView)
        XCTAssertTrue(CovJWait.until(timeout: 10) { controller.tableView(table, numberOfRowsInSection: 0) == 3 })
        let choices = (0 ..< controller.tableView(table, numberOfRowsInSection: 0)).map {
            controller.tableView(table, cellForRowAt: IndexPath(row: $0, section: 0)).textLabel?.text
        }
        XCTAssertEqual(
            choices,
            ["Enter backup passphrase", "Use passphrase from iCloud Keychain", "Choose another backup file"]
        )
    }

    func testRestoreOpensFilesPickerAndIdentifiesMacBackup() throws {
        let controller = WalletBackupViewController(onboarding: true)
        let window = try CovJViewFixture.host(UINavigationController(rootViewController: controller))
        defer { window.isHidden = true }
        let first = IndexPath(row: 0, section: 0)
        XCTAssertEqual(
            controller.tableView(controller.tableView, cellForRowAt: first).textLabel?.text,
            "Choose backup file"
        )
        controller.tableView(controller.tableView, didSelectRowAt: first)
        let picker = try XCTUnwrap(controller.filePicker.active)
        XCTAssertTrue(picker.delegate === controller)
        XCTAssertTrue(CovJWait.until(timeout: 15) {
            picker.viewIfLoaded?.window != nil && picker.presentingViewController != nil
        })
        controller.documentPicker(picker, didPickDocumentsAt: [URL(fileURLWithPath: "/unread.fearlessmacbackup")])
        XCTAssertTrue(
            controller.tableView(controller.tableView, titleForFooterInSection: 0)?
                .contains("Fearless for Mac") == true
        )
    }

    func testBackgroundingInvalidatesThePickerAndIgnoresLateSelection() throws {
        let controller = WalletBackupViewController(onboarding: true)
        let window = try CovJViewFixture.host(UINavigationController(rootViewController: controller))
        defer { window.isHidden = true }
        controller.tableView(controller.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        let picker = try XCTUnwrap(controller.filePicker.active)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertNil(picker.delegate)
        XCTAssertNil(controller.filePicker.active)
        controller.documentPicker(picker, didPickDocumentsAt: [URL(fileURLWithPath: "/late.fearlessmacbackup")])
        XCTAssertTrue(controller.tableView(controller.tableView, titleForFooterInSection: 0)?.contains("Backup locked") == true)
    }

    func testKeyRowsAndPasswordPromptOnSupportedOSVersions() throws {
        let source = InMemoryKeychain()
        let factory = MetaAccountOperationFactory(keystore: source)
        let operation = factory.newMetaAccountOperation(request: MetaAccountImportSeedRequest(
            substrateSeed: "0x" + String(repeating: "31", count: 32), ethereumSeed: nil,
            username: "Wallet", substrateDerivationPath: "", ethereumDerivationPath: nil, cryptoType: .ed25519
        ), isBackuped: false)
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        let wallet = try XCTUnwrap(operation.result).get()
        defer { try? (operation as? PersistenceBoundKeychainOperation)?.rollbackKeychainChanges() }
        let controller = WalletBackupViewController(wallet: wallet)
        let window = try CovJViewFixture.host(UINavigationController(rootViewController: controller))
        defer { window.isHidden = true }
        let table = try XCTUnwrap(controller.tableView)
        let rows = (0 ..< controller.tableView(table, numberOfRowsInSection: 0)).map {
            controller.tableView(table, cellForRowAt: IndexPath(row: $0, section: 0)).textLabel?.text
        }
        XCTAssertEqual(rows.contains("Add YubiKey"), WalletBackupSecurityKey.isSupported)
        let index = try XCTUnwrap(rows.firstIndex(of: "Add backup passphrase"))
        controller.tableView(table, didSelectRowAt: IndexPath(row: index, section: 0))
        let prompt = try XCTUnwrap(controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(prompt.textFields?.count, 2)
        XCTAssertTrue(prompt.textFields?.allSatisfy(\.isSecureTextEntry) == true)
        prompt.textFields?.first?.text = "transient"
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(prompt.textFields?.first?.text ?? "", "")
        XCTAssertTrue(controller.tableView(table, titleForFooterInSection: 0)?.contains("Backup locked") == true)
    }
}
