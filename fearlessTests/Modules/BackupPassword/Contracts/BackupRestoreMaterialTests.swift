import SSFCloudStorage
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class BackupRestoreMaterialTests: XCTestCase {
    func testSeedRestorePreservesBothRootsPathsNameAndCrypto() throws {
        let account = BackupRestoreFixture.seed()
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        XCTAssertEqual(f.input.requests.count, 1)
        let request = try XCTUnwrap(f.input.requests.first)
        guard case let .seed(data) = request.source else { return XCTFail("Expected reviewed seed material") }
        XCTAssertEqual(data.substrateSeed, account.encryptedSeed?.substrateSeed)
        XCTAssertEqual(data.ethereumSeed, account.encryptedSeed?.ethSeed)
        XCTAssertEqual(data.substrateDerivationPath, account.substrateDerivationPath)
        XCTAssertEqual(data.ethereumDerivationPath, account.ethDerivationPath)
        XCTAssertEqual(request.username, account.name)
        XCTAssertEqual(request.cryptoType, .sr25519)
        XCTAssertNil(request.defaultChainId)
        XCTAssertTrue(f.router.alerts.isEmpty)
    }

    func testSubstrateOnlySeedDoesNotInventEthereumMaterialOrPaths() throws {
        let account = OpenBackupAccount(name: "Only substrate", address: "synthetic-backup-address", cryptoType: "SR25519", backupAccountType: [.seed], encryptedSeed: .init(substrateSeed: "0xsynthetic", ethSeed: nil))
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        guard case let .seed(data) = try XCTUnwrap(f.input.requests.first).source else { return XCTFail("Expected seed") }
        XCTAssertEqual(data.substrateSeed, "0xsynthetic")
        XCTAssertEqual(data.substrateDerivationPath, "")
        XCTAssertNil(data.ethereumSeed)
        XCTAssertNil(data.ethereumDerivationPath)
    }

    func testMnemonicRestorePreservesPhraseAndSeparateDerivationPaths() throws {
        let account = BackupRestoreFixture.mnemonic()
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        guard case let .mnemonic(data) = try XCTUnwrap(f.input.requests.first).source else { return XCTFail("Expected mnemonic") }
        XCTAssertEqual(f.input.phrases, [BackupRestoreFixture.phrase])
        XCTAssertEqual(data.mnemonic.toString(), BackupRestoreFixture.phrase)
        XCTAssertEqual(data.substrateDerivationPath, account.substrateDerivationPath)
        XCTAssertEqual(data.ethereumDerivationPath, account.ethDerivationPath)
    }

    func testJsonRestorePreservesBothKeystoresAndReviewedPassword() throws {
        let account = BackupRestoreFixture.json()
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        guard case let .keystore(data) = try XCTUnwrap(f.input.requests.first).source else { return XCTFail("Expected keystore") }
        XCTAssertEqual(data.substrateKeystore, "synthetic-substrate-json")
        XCTAssertEqual(data.ethereumKeystore, "synthetic-ethereum-json")
        XCTAssertEqual(data.substratePassword, BackupRestoreFixture.password)
        XCTAssertEqual(data.ethereumPassword, BackupRestoreFixture.password)
    }

    func testSubstrateOnlyJsonDoesNotInventEthereumPassword() throws {
        let account = BackupRestoreFixture.json(ethereum: false)
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        guard case let .keystore(data) = try XCTUnwrap(f.input.requests.first).source else { return XCTFail("Expected keystore") }
        XCTAssertEqual(data.substratePassword, BackupRestoreFixture.password)
        XCTAssertNil(data.ethereumKeystore)
        XCTAssertNil(data.ethereumPassword)
    }

    func testNumericLegacyCryptoIdentifierRestoresCorrectAlgorithm() throws {
        var account = BackupRestoreFixture.seed()
        account.cryptoType = String(CryptoType.ed25519.rawValue)
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.receive(account)
        XCTAssertEqual(f.input.requests.first?.cryptoType, .ed25519)
    }

    func testUnknownCryptoIdentifierCannotImportMaterial() throws {
        let f = try BackupRestoreFixture()
        var account = BackupRestoreFixture.seed()
        account.cryptoType = "unknown-signature-algorithm"
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
        XCTAssertEqual(f.logger.errors.count, 1)
    }

    func testMissingRequiredBackupMetadataOrUndeterminedSourceFailsBeforeImport() throws {
        for missing in 0 ..< 3 {
            let f = try BackupRestoreFixture()
            var account = BackupRestoreFixture.seed()
            if missing == 0 {
                account.name = nil
            }
            if missing == 1 {
                account.cryptoType = nil
            }
            if missing == 2 {
                account.backupAccountType = nil
                account.encryptedSeed = nil
            }
            try f.receive(account)
            XCTAssertTrue(f.input.requests.isEmpty, "Missing field \(missing)")
            XCTAssertEqual(f.router.alerts.count, 1)
        }
    }

    func testEmptyBackupTypesCannotFallThroughToAnUnreviewedSource() throws {
        let f = try BackupRestoreFixture()
        var account = BackupRestoreFixture.seed()
        account.backupAccountType = []
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
    }

    func testMissingSeedMaterialCannotImportEmptyKeys() throws {
        let f = try BackupRestoreFixture()
        var account = BackupRestoreFixture.seed()
        account.encryptedSeed = nil
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
    }

    func testInvalidMnemonicCannotFallBackToOtherMaterial() throws {
        let f = try BackupRestoreFixture(accounts: [.init(account: BackupRestoreFixture.mnemonic(), current: true)])
        f.input.rejectMnemonic = true
        try f.receive(BackupRestoreFixture.mnemonic())
        XCTAssertEqual(f.input.phrases, [BackupRestoreFixture.phrase])
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
    }

    func testLegacyMnemonicUsesAnEmptyMissingPathAndPreservesTheOtherPath() throws {
        for substrate in [true, false] {
            let f = try BackupRestoreFixture(accounts: [.init(account: BackupRestoreFixture.mnemonic(), current: true)])
            var account = BackupRestoreFixture.mnemonic()
            if substrate {
                account.substrateDerivationPath = nil
            } else {
                account.ethDerivationPath = nil
            }
            try f.receive(account)
            guard case let .mnemonic(data) = try XCTUnwrap(f.input.requests.first).source else {
                return XCTFail("Restore must keep using the selected backup's phrase")
            }
            XCTAssertEqual(data.mnemonic.toString(), BackupRestoreFixture.phrase)
            XCTAssertEqual(data.substrateDerivationPath, account.substrateDerivationPath ?? "")
            XCTAssertEqual(data.ethereumDerivationPath, account.ethDerivationPath ?? "")
            XCTAssertTrue(f.router.alerts.isEmpty)
        }
    }

    func testMissingSubstrateKeystoreCannotImportOnlyEthereumMaterial() throws {
        let f = try BackupRestoreFixture(accounts: [.init(account: BackupRestoreFixture.json(), current: true)])
        var account = BackupRestoreFixture.json()
        account.json = .init(substrateJson: nil, ethJson: "synthetic-ethereum-json")
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
    }

    func testMissingJsonContainerCannotImportEmptyMaterial() throws {
        let f = try BackupRestoreFixture(accounts: [.init(account: BackupRestoreFixture.json(), current: true)])
        var account = BackupRestoreFixture.json()
        account.json = nil
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count, 1)
    }

    func testReturnedBackupMustMatchTheSelectedAddress() throws {
        let f = try BackupRestoreFixture()
        var account = BackupRestoreFixture.seed()
        account.address = "different-synthetic-backup-address"
        try f.receive(account)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.alerts.count + f.router.errors.count, 1)
    }
}
