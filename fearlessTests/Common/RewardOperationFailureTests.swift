import RobinHood
import XCTest
@testable import fearless

final class RewardOperationFailureTests: XCTestCase {
    private let failure = NSError(domain: "reward-dependency", code: 42)

    private func assertFailure(
        service: RewardCalculatorServiceProtocol,
        manager: OperationManagerProtocol,
        expected: NSError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "failed dependency completes calculator operation")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient)
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed, file: file, line: line)
        guard status == .completed else { return }
        XCTAssertTrue(operation.isFinished, file: file, line: line)
        XCTAssertFalse(operation.isExecuting, file: file, line: line)
        guard case let .failure(error)? = operation.result else {
            XCTFail("Failed reward dependencies must not produce an estimate", file: file, line: line)
            return
        }
        XCTAssertEqual(error as NSError, expected, file: file, line: line)
    }

    func testPortionDurationFailureCompletesTheRequestWithTheOriginalError() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        fixture.duration.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
    }

    func testPortionValidatorFailureCompletesTheRequestWithTheOriginalError() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        fixture.era.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
    }

    func testPortionMissingRuntimeCompletesTheRequestInsteadOfLeavingItExecuting() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        fixture.registry.hasRuntime = false
        assertFailure(
            service: fixture.service, manager: fixture.manager,
            expected: ChainRegistryError.runtimeMetadaUnavailable as NSError
        )
    }

    func testPortionInitialStorageFailureCompletesSubsequentRequests() throws {
        let fixture = try PortionServiceFixture(); fixture.storage.failure = failure; fixture.load()
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
    }

    func testPortionInitialConnectionFailureCompletesSubsequentRequests() throws {
        let fixture = try PortionServiceFixture(); fixture.registry.hasConnection = false; fixture.load()
        assertFailure(
            service: fixture.service, manager: fixture.manager,
            expected: ChainRegistryError.connectionUnavailable as NSError
        )
    }

    func testPortionRequestAfterDependencyRecoveryUsesTheCachedReward() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        fixture.duration.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
        fixture.duration.failure = nil
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
    }

    func testInflationDurationFailureCompletesTheRequestWithTheOriginalError() throws {
        let fixture = try cachedInflation()
        fixture.duration.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
    }

    func testInflationValidatorFailureCompletesTheRequestWithTheOriginalError() throws {
        let fixture = try cachedInflation()
        fixture.era.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
    }

    func testInflationMissingRuntimeCompletesTheRequestInsteadOfLeavingItExecuting() throws {
        let fixture = try cachedInflation()
        fixture.registry.hasRuntime = false
        assertFailure(
            service: fixture.service, manager: fixture.manager,
            expected: ChainRegistryError.runtimeMetadaUnavailable as NSError
        )
    }

    func testInflationRequestAfterDependencyRecoveryUsesCachedIssuance() throws {
        let fixture = try cachedInflation()
        fixture.era.failure = failure
        assertFailure(service: fixture.service, manager: fixture.manager, expected: failure)
        fixture.era.failure = nil
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 13.5)
    }

    private func cachedInflation() throws -> InflationStorageFixture {
        let fixture = try InflationStorageFixture()
        try fixture.storeIssuance("1000")
        fixture.service.setup()
        _ = try fixture.calculator()
        return fixture
    }
}
