import SSFUtils
@testable import fearless
import XCTest

final class EraPagingFailureTests: XCTestCase {
    func testMissingConnectionReportsFailureWithoutCrashing() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.hasConnection = false
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testMissingRuntimeCannotPublishPartialSnapshot() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.hasRuntime = false
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testCoderFactoryFailureDoesNotStartStorageRequests() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.runtime.factoryError = CommonError.internal
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testOverviewRequestFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.erasStakersOverview)
    }

    func testNominatorPageFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.erasStakersPaged)
    }

    func testPreferencesRequestFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.validatorPrefs)
    }

    func testNewFetchRecoversAfterPriorStorageFailure() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: .erasStakersOverview)
            .toHex(includePrefix: true)
        assertFailure(fixture)
        fixture.registry.engine.failedPrefix = nil
        let delivered = expectation(description: "recovered snapshot")
        var snapshot: EraStakersInfo?
        fixture.service.fetchEraStakersPaged(activeEra: 8) { snapshot = $0; delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        XCTAssertEqual(snapshot?.activeEra, 8)
        XCTAssertTrue(try XCTUnwrap(snapshot).validators.isEmpty)
    }

    private func assertRequestFailure(_ path: fearless.StorageCodingPath) throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: path)
            .toHex(includePrefix: true)
        assertFailure(fixture)
    }

    private func assertFailure(_ fixture: EraPagingFixture) {
        let failed = expectation(description: "operation failure reported")
        fixture.logger.onError = { failed.fulfill() }
        fixture.service.fetchEraStakersPaged(activeEra: 7) { _ in
            XCTFail("Failed fetch must not publish an incomplete validator snapshot")
        }
        wait(for: [failed], timeout: 2)
        XCTAssertFalse(fixture.logger.errors.isEmpty)
        fixture.logger.onError = nil
    }
}
