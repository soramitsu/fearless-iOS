import XCTest
@testable import fearless

final class ParachainRewardFailureTests: XCTestCase {
    func testStorageFailureCompletesCalculatorRequest() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        fixture.operations.storage.failure = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testIdentityFailureCompletesCalculatorRequest() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        fixture.operations.identities.failure = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testMissingConnectionFailureCompletesCalculatorRequest() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        fixture.operations.registry.hasConnection = false
        fixture.assertFailure(expected: ChainRegistryError.connectionUnavailable as NSError)
    }

    func testMissingRuntimeFailureCompletesCalculatorRequest() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        fixture.operations.registry.hasRuntime = false
        fixture.assertFailure(expected: ChainRegistryError.runtimeMetadaUnavailable as NSError)
    }

    func testFailedRequestCanRecoverUsingCachedIssuance() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        fixture.operations.storage.failure = fixture.failure; fixture.assertFailure(expected: fixture.failure)
        fixture.operations.storage.failure = nil
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
    }

    func testInitialRuntimeFailureCompletesPendingCalculator() throws {
        let fixture = try ParachainRewardStorageFixture(failingRuntime: true)
        try fixture.storeIssuance("1000"); fixture.service.setup(); fixture.assertFailure()
    }

    func testMissingRuntimeDuringInitialSubscriptionCompletesPendingCalculator() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.storeIssuance("1000")
        fixture.operations.registry.hasRuntime = false; fixture.service.setup()
        fixture.assertFailure(expected: ChainRegistryError.runtimeMetadaUnavailable as NSError)
    }
}
