import XCTest
@testable import fearless

final class StakingMainOperationContractTests: XCTestCase {
    func testRewardOperationPublishesCurrentEngineOnMainDelivery() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardCalculator(from: fixture.reward)
        fixture.finish(try XCTUnwrap(fixture.reward.operations.last), .success(fixture.reward.engine))
        XCTAssertEqual(fixture.output.calculators.count, 1); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testRewardOperationFailureUsesCalculatorErrorChannel() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardCalculator(from: fixture.reward)
        fixture.finish(try XCTUnwrap(fixture.reward.operations.last), .failure(fixture.failure))
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["calculator"])
        XCTAssertEqual(fixture.output.errors.first?.1 as NSError?, fixture.failure)
    }

    func testEraOperationPublishesEraAndRequestsCountdown() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor
            .provideEraStakersInfo(from: fixture.era)
        fixture.finish(
            try XCTUnwrap(fixture.era.operations.last),
            .success(EraStakersInfo(activeEra: 19, validators: []))
        )
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [19]); XCTAssertEqual(
            fixture.countdown.operations.count,
            1
        )
    }

    func testEraFailureUsesEraErrorChannelRatherThanCalculatorError() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideEraStakersInfo(from: fixture.era)
        fixture.finish(try XCTUnwrap(fixture.era.operations.last), .failure(fixture.failure))
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["eraStakersInfo"])
    }

    func testNetworkOperationPublishesStakeAndDurationWithoutReformatting() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.provideNetworkStakingInfo()
        fixture.finish(try XCTUnwrap(fixture.network.operations.last), .success(StakingMainNetwork.value))
        let info = try XCTUnwrap(fixture.output.networks.last)
        XCTAssertEqual(info.relaychainInfo?.totalStake, 1234)
        XCTAssertEqual(info.baseInfo.minimalBalance, 100)
        XCTAssertEqual(info.baseInfo.lockUpPeriod, 28)
    }

    func testNetworkOperationFailureUsesNetworkErrorChannel() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.provideNetworkStakingInfo()
        fixture.finish(try XCTUnwrap(fixture.network.operations.last), .failure(fixture.failure))
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["networkStakingInfo"])
    }

    func testNetworkWithoutRuntimeReportsUnavailableWithoutScheduling() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideNetworkStakingInfo()
        XCTAssertTrue(fixture.network.operations.isEmpty)
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["networkStakingInfo"])
    }

    func testNetworkWithoutChainDoesNotInventFailure() throws {
        let fixture = try StakingMainFixture(hasAsset: false); fixture.interactor.provideNetworkStakingInfo()
        XCTAssertTrue(fixture.network.operations.isEmpty); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCountdownWithoutRuntimeReportsUnavailable() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.fetchEraCompletionTime()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.first).get())
        XCTAssertTrue(fixture.countdown.operations.isEmpty)
    }

    func testCountdownWithoutConnectionReportsUnavailable() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.registry.hasConnection = false
        fixture.interactor.fetchEraCompletionTime()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.first).get())
        XCTAssertTrue(fixture.countdown.operations.isEmpty)
    }

    func testCountdownReturnsExactCurrentEraAndTiming() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.fetchEraCompletionTime()
        fixture.finish(try XCTUnwrap(fixture.countdown.operations.last), .success(PoolMainCountdown.value))
        let value = try XCTUnwrap(fixture.output.countdowns.last).get()
        XCTAssertEqual(value.activeEra, 3); XCTAssertEqual(value.currentEra, 4)
    }

    func testCountdownFailureIsDeliveredToItsOwnResultChannel() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.fetchEraCompletionTime()
        fixture.finish(try XCTUnwrap(fixture.countdown.operations.last), .failure(fixture.failure))
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.last).get()) {
            XCTAssertEqual($0 as NSError, fixture.failure)
        }
    }

    func testRewardCompletionAfterInteractorDestructionHasNoOutput() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardCalculator(from: fixture.reward)
        let operation = try XCTUnwrap(fixture.reward.operations.last); fixture.interactor = nil
        fixture.finish(operation, .success(fixture.reward.engine))
        XCTAssertTrue(fixture.output.calculators.isEmpty)
    }

    func testOlderRewardSuccessCannotOverwriteNewerRewardFailure() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardCalculator(from: fixture.reward)
        let first = try XCTUnwrap(fixture.reward.operations.last)
        fixture.interactor.provideRewardCalculator(from: fixture.reward)
        fixture.finish(try XCTUnwrap(fixture.reward.operations.last), .failure(fixture.failure))
        fixture.finish(first, .success(fixture.reward.engine))
        XCTAssertTrue(fixture.output.calculators.isEmpty)
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["calculator"])
    }

    func testOlderEraErrorCannotReplaceNewerEraSuccess() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideEraStakersInfo(from: fixture.era)
        let first = try XCTUnwrap(fixture.era.operations.last)
        fixture.interactor.provideEraStakersInfo(from: fixture.era)
        fixture.finish(
            try XCTUnwrap(fixture.era.operations.last),
            .success(EraStakersInfo(activeEra: 20, validators: []))
        )
        fixture.finish(first, .failure(fixture.failure))
        XCTAssertTrue(fixture.output.errors.isEmpty); XCTAssertEqual(fixture.output.eras.map(\.activeEra), [20])
    }

    func testOlderNetworkFailureCannotReplaceNewerNetworkSuccess() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.provideNetworkStakingInfo()
        let first = try XCTUnwrap(fixture.network.operations.last)
        fixture.interactor.provideNetworkStakingInfo()
        fixture.finish(try XCTUnwrap(fixture.network.operations.last), .success(StakingMainNetwork.value))
        fixture.finish(first, .failure(fixture.failure))
        XCTAssertTrue(fixture.output.errors.isEmpty); XCTAssertEqual(fixture.output.networks.count, 1)
    }

    func testOlderCountdownFailureCannotReplaceNewerSuccess() throws {
        let fixture = try StakingMainFixture(hasRuntime: true); fixture.interactor.fetchEraCompletionTime()
        let first = try XCTUnwrap(fixture.countdown.operations.last)
        fixture.interactor.fetchEraCompletionTime()
        fixture.finish(try XCTUnwrap(fixture.countdown.operations.last), .success(PoolMainCountdown.value))
        fixture.finish(first, .failure(fixture.failure))
        XCTAssertEqual(fixture.output.countdowns.count, 1)
        XCTAssertNoThrow(try XCTUnwrap(fixture.output.countdowns.last).get())
    }

    func testQueuedRewardDeliveryRechecksLatestRequestOnMainThread() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardCalculator(from: fixture.reward)
        fixture.manager.finish(try XCTUnwrap(fixture.reward.operations.last), result: .success(fixture.reward.engine))
        fixture.interactor.provideRewardCalculator(from: fixture.reward); fixture.flush()
        XCTAssertTrue(fixture.output.calculators.isEmpty)
        fixture.finish(try XCTUnwrap(fixture.reward.operations.last), .success(fixture.reward.engine))
        XCTAssertEqual(fixture.output.calculators.count, 1)
    }
}
