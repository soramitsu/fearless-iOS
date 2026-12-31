import XCTest
@testable import fearless

@MainActor
final class BackupCreatePersistenceTests: XCTestCase {
    func testUnavailableCloudServiceCannotMarkBackedUp() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let subject = try fixture.make(.seed)
        subject.cloudStorage = nil
        subject.createAndBackupAccount(password: BackupCreateFixture.password)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
        let error = try XCTUnwrap(fixture.output.errors.first as? BackupCreatePasswordError)
        guard case .unavailableCloudStorage = error else { return XCTFail("Expected unavailable cloud") }
    }

    func testCloudFailureIsReportedWithoutLocalBackupStatusChange() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.cloud.failure = BackupCreateFixtureError.cloud
        try fixture.start()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.cloud.calls.count, 1)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testLocalPersistenceFailureIsReportedAfterVerifiedCloudUpload() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.repository.failure = BackupCreateFixtureError.repository
        try fixture.start()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.cloud.calls.count, 1)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testHeldCloudReadbackCannotMarkWalletBeforeVerificationCompletes() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let entered = expectation(description: "Cloud readback suspended")
        fixture.cloud.hold = true
        fixture.cloud.onCall = { entered.fulfill() }
        try fixture.start()
        await fulfillment(of: [entered], timeout: 3)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
        XCTAssertEqual(fixture.output.completions, 0)
        fixture.cloud.release()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.repository.saved, [fixture.wallet.replacingIsBackuped(true)])
        XCTAssertEqual(fixture.output.completions, 1)
    }

    func testSelectionReplacementWhileCloudWaitsCannotMarkAnotherWallet() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let entered = expectation(description: "Captured wallet upload suspended")
        fixture.cloud.hold = true
        fixture.cloud.onCall = { entered.fulfill() }
        try fixture.start()
        await fulfillment(of: [entered], timeout: 3)
        let replacement = AccountGenerator.generateMetaAccount().replacingIsBackuped(false)
        fixture.settings.internalValue = replacement
        fixture.cloud.release()
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.repository.saved, [fixture.wallet.replacingIsBackuped(true)])
        XCTAssertEqual(fixture.settings.value, replacement)
        XCTAssertEqual(fixture.output.completions, 1)
    }
}
