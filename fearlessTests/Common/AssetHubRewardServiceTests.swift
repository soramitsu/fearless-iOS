import XCTest
import RobinHood
@testable import fearless

final class AssetHubRewardServiceTests: XCTestCase {
    func testServiceUsesPriorEraObservedRewardAndRejectsRequestBeforeSetup() throws {
        let fixture = try Fixture()
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchCalculatorOperation()))
        fixture.service.setup()
        let engine = try fixture.execute(fixture.service.fetchCalculatorOperation())
        let value = try engine.calculateEarnings(amount: 100, validatorAccountId: fixture.validators.first, isCompound: false, period: .day)
        XCTAssertEqual(NSDecimalNumber(decimal: value).doubleValue, 17.7777777777778, accuracy: 0.000000001)
        XCTAssertEqual(fixture.era.setups, 1)
        XCTAssertEqual(Set(fixture.storage.requestedPaths.map(\.itemName)), Set([StorageCodingPath.totalValidatorReward.itemName, StorageCodingPath.rewardPointsPerValidator.itemName]))
    }

    func testServicePreservesDependencyFailureAndDoesNotInventMissingReward() throws {
        let fixture = try Fixture()
        fixture.service.setup()
        let failure = NSError(domain: "asset-hub-reward", code: 42)
        fixture.era.failure = failure
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchCalculatorOperation())) { XCTAssertEqual($0 as NSError, failure) }
        fixture.era.failure = nil
        fixture.storage.entries.removeValue(forKey: StorageCodingPath.totalValidatorReward.itemName)
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchCalculatorOperation()))
    }

    func testThrottleInvalidatesAlreadyCreatedOperationAndSetupStartsFreshGeneration() throws {
        let fixture = try Fixture()
        fixture.service.setup()
        fixture.manager.queue.isSuspended = true
        let stale = fixture.service.fetchCalculatorOperation()
        fixture.service.throttle()
        fixture.service.setup()
        fixture.manager.queue.isSuspended = false
        XCTAssertThrowsError(try fixture.execute(stale))
        XCTAssertNoThrow(try fixture.execute(fixture.service.fetchCalculatorOperation()))
    }

    func testUnavailableRuntimeOrConnectionCannotProduceAnEstimate() throws {
        let fixture = try Fixture()
        fixture.service.setup()
        fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchCalculatorOperation()))
        fixture.registry.hasRuntime = true
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchCalculatorOperation()))
    }

    private final class Fixture {
        let registry: ParachainOperationRegistry
        let validators = RelayValidatorMergeFixture()
        let storage = PoolOperationStorage()
        let era = RewardEraService()
        let duration = RewardDurationFactory()
        let manager = RewardServiceOperationManager()
        let service: AssetHubRewardCalculatorService

        init() throws {
            registry = try ParachainOperationRegistry()
            let runtime = try AssetHubRuntimeFixture(name: "polkadot")
            registry.runtimeOverride = runtime
            era.validators = try [validators.validator(validators.first), validators.validator(validators.second)]
            manager.queue.maxConcurrentOperationCount = 1
            try storage.put(.totalValidatorReward, value: "100")
            try storage.put(.rewardPointsPerValidator, value: ["total": "3", "individual": [[validators.first.base64EncodedString(), "2"], [validators.second.base64EncodedString(), "1"]]])
            service = AssetHubRewardCalculatorService(chainId: runtime.chainId, registry: registry, validators: era, storage: storage, manager: manager, duration: duration)
        }

        func execute<Value>(_ operation: BaseOperation<Value>) throws -> Value {
            let done = XCTestExpectation(description: "reward operation")
            operation.completionBlock = { done.fulfill() }
            manager.enqueue(operations: [operation], in: .transient)
            guard XCTWaiter.wait(for: [done], timeout: 2) == .completed else {
                throw NSError(domain: "reward operation timed out", code: 1)
            }
            return try operation.extractNoCancellableResultData()
        }
    }
}
