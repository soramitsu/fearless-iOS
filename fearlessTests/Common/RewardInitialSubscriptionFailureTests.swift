import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import XCTest
@testable import fearless

final class RewardInitialSubscriptionFailureTests: XCTestCase {
    private func storeMalformedIssuance(_ fixture: InflationStorageFixture) throws {
        let item = ChainStorageItem(identifier: fixture.key, data: Data([0xFF]))
        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            fixture.facade.createRepository()
        let operation = repository.saveOperation({ [item] }, { [] })
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        _ = try XCTUnwrap(operation.result).get()
    }

    private func assertFailure(
        _ fixture: InflationStorageFixture, expected: NSError? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "initial issuance failure completes calculator")
        operation.completionBlock = { completed.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed, file: file, line: line)
        guard status == .completed else { return }
        guard case let .failure(error)? = operation.result else {
            XCTFail("Invalid initial issuance must not produce an estimate", file: file, line: line); return
        }
        if let expected { XCTAssertEqual(error as NSError, expected, file: file, line: line) }
    }

    func testMissingRuntimeDuringInitialSubscriptionCompletesWithProviderError() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        fixture.registry.hasRuntime = false; fixture.service.setup()
        assertFailure(fixture, expected: ChainRegistryError.runtimeMetadaUnavailable as NSError)
    }

    func testMalformedInitialScaleIssuanceCompletesWithDecodingFailure() throws {
        let fixture = try InflationStorageFixture(); try storeMalformedIssuance(fixture)
        fixture.service.setup(); assertFailure(fixture)
    }

    func testMalformedInitialIssuanceCanRecoverAfterReplacementAndRestart() throws {
        let fixture = try InflationStorageFixture(); try storeMalformedIssuance(fixture)
        fixture.service.setup(); assertFailure(fixture)
        fixture.service.throttle(); try fixture.storeIssuance("1000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 13.5)
    }

    func testThrottleCompletesPendingCalculatorBeforeFirstIssuanceArrives() throws {
        let fixture = try InflationStorageFixture(); fixture.service.setup()
        let subscribed = expectation(description: "issuance subscription started")
        fixture.provider.whenSubscriptionsReach(1) { subscribed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [subscribed], timeout: 2), .completed)
        let operation = fixture.service.fetchCalculatorOperation()
        let pending = expectation(description: "calculator needs first issuance")
        pending.isInverted = true
        let completed = expectation(description: "throttle completes pending calculator")
        operation.completionBlock = { pending.fulfill(); completed.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 0.1), .completed)
        fixture.service.throttle(); fixture.service.throttle()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed)
        guard status == .completed else { return }
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) {
            XCTAssertEqual($0 as NSError, BaseOperationError.parentOperationCancelled as NSError)
        }
    }

    func testThrottlePreservesAnAlreadyDecodedIssuanceSnapshot() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        fixture.service.setup(); _ = try fixture.calculator(); fixture.service.throttle()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 13.5)
    }
}
