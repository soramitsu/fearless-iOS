import SoraKeystore
import XCTest
@testable import fearless

@MainActor
final class BackupCreateSeedTests: XCTestCase {
    func testTwoEcosystemSeedsRetainDistinctMaterialAndDerivationPolicy() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        let call = try XCTUnwrap(fixture.cloud.calls.first)
        XCTAssertEqual(call.account.encryptedSeed?.substrateSeed, "0x" + String(repeating: "11", count: 32))
        XCTAssertEqual(call.account.encryptedSeed?.ethSeed, "0x" + String(repeating: "22", count: 32))
        XCTAssertEqual(call.account.substrateDerivationPath, "//reviewed")
        XCTAssertEqual(call.account.ethDerivationPath, "")
        XCTAssertEqual(call.account.cryptoType, "SR25519")
        XCTAssertEqual(call.account.address, fixture.wallet.backupAddress)
        XCTAssertEqual(call.password, BackupCreateFixture.password)
        XCTAssertEqual(call.account.backupAccountType, [.seed])
        XCTAssertEqual(fixture.repository.saved, [fixture.wallet.replacingIsBackuped(true)])
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertTrue(fixture.output.mainThreadFlags.allSatisfy { $0 })
    }

    func testSubstrateOnlySeedBackupDoesNotReadEthereumMaterial() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(accounts: [fixture.account()])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertNil(fixture.cloud.calls.first?.account.encryptedSeed?.ethSeed)
        XCTAssertFalse(fixture.keychain.reads.contains(fixture.ethereumSeedTag))
    }

    func testMissingEd25519SeedUsesItsSupportedSecretKeyFallback() async throws {
        let fixture = try BackupCreateFixture(crypto: .ed25519)
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.substrateSeedTag)
        fixture.keychain.values[fixture.substrateKeyTag] = Data(repeating: 0x33, count: 32)
        try fixture.start(accounts: [fixture.account()])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertEqual(
            fixture.cloud.calls.first?.account.encryptedSeed?.substrateSeed,
            "0x" + String(repeating: "33", count: 32)
        )
        XCTAssertEqual(fixture.cloud.calls.first?.account.cryptoType, "ED25519")
    }

    func testSr25519MissingSeedDoesNotExportItsUnsupportedSecretKey() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.substrateSeedTag)
        fixture.keychain.values[fixture.substrateKeyTag] = Data(repeating: 0x33, count: 64)
        try fixture.start(accounts: [fixture.account()])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertFalse(fixture.keychain.reads.contains(fixture.substrateKeyTag))
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testSeedReadFailureCannotBeHiddenBySecretKeyFallback() async throws {
        let fixture = try BackupCreateFixture(crypto: .ed25519)
        defer { fixture.cleanup() }
        fixture.keychain.failures[fixture.substrateSeedTag] = BackupCreateFixtureError.export
        fixture.keychain.values[fixture.substrateKeyTag] = Data(repeating: 0x33, count: 32)
        try fixture.start(accounts: [fixture.account()])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertFalse(fixture.keychain.reads.contains(fixture.substrateKeyTag))
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testSecondMissingSeedPreventsPartialCloudBackup() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.ethereumSeedTag)
        try fixture.start()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.keychain.reads.contains(fixture.substrateSeedTag))
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testSeedWithoutOptionalSubstratePathStillBacksUpMaterial() async throws {
        let fixture = try BackupCreateFixture(path: "")
        defer { fixture.cleanup() }
        fixture.keychain.values.removeValue(forKey: fixture.substratePathTag)
        try fixture.start()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertNil(fixture.cloud.calls.first?.account.substrateDerivationPath)
    }
}
