import XCTest
@testable import fearless

@MainActor
final class BackupCreateMnemonicTests: XCTestCase {
    func testMnemonicBackupUsesCapturedWalletEntropyAndBothReviewedPaths() async throws {
        let fixture = try BackupCreateFixture(mnemonic: true)
        defer { fixture.cleanup() }
        try fixture.start(.mnemonic)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        let account = try XCTUnwrap(fixture.cloud.calls.first?.account)
        XCTAssertEqual(account.passphrase, Array(repeating: "abandon", count: 11).joined(separator: " ") + " about")
        XCTAssertEqual(account.substrateDerivationPath, "//reviewed")
        XCTAssertEqual(account.ethDerivationPath, "//44//60//0/0/7")
        XCTAssertEqual(account.address, fixture.wallet.backupAddress)
        XCTAssertEqual(account.name, fixture.wallet.name)
        XCTAssertEqual(account.backupAccountType, [.passphrase])
        XCTAssertNil(account.encryptedSeed)
        XCTAssertNil(account.json)
        XCTAssertEqual(fixture.output.completions, 1)
    }

    func testMissingMnemonicEntropyCannotMarkWalletBackedUp() async throws {
        let fixture = try BackupCreateFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.entropyTag)
        try fixture.start(.mnemonic)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testMissingEthereumMnemonicPathPreventsIncompleteBackup() async throws {
        let fixture = try BackupCreateFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.ethereumPathTag)
        try fixture.start(.mnemonic)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testMissingSubstrateMnemonicPathUsesExplicitRootPath() async throws {
        let fixture = try BackupCreateFixture(mnemonic: true, path: "")
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.substratePathTag)
        try fixture.start(.mnemonic)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.cloud.calls.first?.account.substrateDerivationPath, "")
        XCTAssertEqual(fixture.output.completions, 1)
    }
}
