import XCTest
@testable import fearless

@MainActor
final class BackupCreateJsonTests: XCTestCase {
    func testJsonExportPreservesExactWalletAccountPasswordAndEcosystemMaterial() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(.keystore)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        let expected = try fixture.accounts()
        XCTAssertEqual(fixture.exporter.calls.count, 2)
        for (call, info) in zip(fixture.exporter.calls, expected) {
            XCTAssertEqual(call.account, info.account)
            XCTAssertEqual(call.password, BackupCreateFixture.password)
            XCTAssertEqual(call.metaId, fixture.wallet.metaId)
            XCTAssertEqual(call.address, try AddressFactory.address(for: info.account.accountId, chain: info.chain))
            XCTAssertNil(call.accountId)
            XCTAssertNil(call.genesis)
        }
        let account = try XCTUnwrap(fixture.cloud.calls.first?.account)
        XCTAssertEqual(account.json?.substrateJson, "synthetic-substrate-json")
        XCTAssertEqual(account.json?.ethJson, "synthetic-ethereum-json")
        XCTAssertEqual(account.backupAccountType, [.json])
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertEqual(fixture.repository.saved, [fixture.wallet.replacingIsBackuped(true)])
    }

    func testFirstJsonExportFailureStopsBeforeOtherAccountOrCloud() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.exporter.failIndex = 0
        try fixture.start(.keystore)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.exporter.calls.count, 1)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testSecondJsonExportFailureCannotUploadPartialBackup() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.exporter.failIndex = 1
        try fixture.start(.keystore)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.exporter.calls.count, 2)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testNonUtf8JsonExportCannotBecomeAnIncompleteCloudBackup() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.exporter.invalidIndex = 0
        try fixture.start(.keystore)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.exporter.calls.count, 1)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }
}
