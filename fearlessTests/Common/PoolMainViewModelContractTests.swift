import BigInt
import XCTest
@testable import fearless

final class PoolMainViewModelContractTests: XCTestCase {
    func testEstimationPreservesAbsoluteAmountAndAsset() {
        let fixture = PoolMainModelFixture()
        let model = fixture.estimate(amount: Decimal(string: "1.2345"))
        XCTAssertEqual(model.amount, Decimal(string: "1.2345"))
        XCTAssertEqual(model.assetBalance.value(for: fixture.locale).symbol, "POOL")
        XCTAssertEqual(model.inputLimit, StakingConstants.maxAmount)
    }

    func testMissingRewardEngineKeepsEstimateUnavailable() {
        let fixture = PoolMainModelFixture()
        XCTAssertNil(fixture.estimate(amount: 10).rewardViewModel)
    }

    func testReadyEngineProducesBothMonthlyAndYearlyReward() throws {
        let fixture = PoolMainModelFixture()
        let model = fixture.estimate(amount: 100, calculator: RewardEngineFixture.portion())
        let reward = try XCTUnwrap(model.rewardViewModel).value(for: fixture.locale)
        XCTAssertFalse(reward.monthlyReward.amount.isEmpty)
        XCTAssertFalse(reward.yearlyReward.amount.isEmpty)
        XCTAssertNotEqual(reward.monthlyReward.amount, reward.yearlyReward.amount)
    }

    func testMissingInputStaysAbsentWhileRewardPercentageRemainsAvailable() {
        let fixture = PoolMainModelFixture()
        let model = fixture.estimate(amount: nil, calculator: RewardEngineFixture.portion())
        XCTAssertNil(model.amount); XCTAssertNotNil(model.rewardViewModel)
    }

    func testBalanceIsConvertedFromPlanksOnce() {
        let fixture = PoolMainModelFixture()
        let model = fixture.estimate(amount: 1, account: AccountInfo(ethBalance: 1234))
        XCTAssertTrue(model.assetBalance.value(for: fixture.locale).balance?.contains("12.34") == true)
    }

    func testMissingAccountHasZeroAvailableBalance() {
        let fixture = PoolMainModelFixture()
        let model = fixture.estimate(amount: nil)
        XCTAssertTrue(model.assetBalance.value(for: fixture.locale).balance?.contains("0") == true)
    }

    func testAllNetworkLimitsHaveIndependentValuesAndTitles() {
        let fixture = PoolMainModelFixture()
        let models = fixture.factory.buildNetworkInfoViewModels(networkInfo: StakingPoolNetworkInfo(
            minJoinBond: 123, minCreateBond: 456, existingPoolsCount: 7,
            possiblePoolsCount: 8, maxMembersInPool: 9, maxPoolsMembers: 10
        ), chainAsset: fixture.asset).map { $0.value(for: fixture.locale) }
        XCTAssertEqual(models.count, 6); XCTAssertEqual(Set(models.map(\.title)).count, 6)
        XCTAssertTrue(models[0].value.contains("1.23")); XCTAssertTrue(models[1].value.contains("4.56"))
        XCTAssertEqual(Array(models.dropFirst(2).map(\.value)), ["7", "8", "9", "10"])
    }

    func testAbsentNetworkLimitsAreOmitted() {
        let fixture = PoolMainModelFixture()
        let models = fixture.factory.buildNetworkInfoViewModels(networkInfo: StakingPoolNetworkInfo(
            minJoinBond: nil, minCreateBond: nil, existingPoolsCount: nil,
            possiblePoolsCount: nil, maxMembersInPool: nil, maxPoolsMembers: nil
        ), chainAsset: fixture.asset)
        XCTAssertTrue(models.isEmpty)
    }

    func testZeroLimitsRemainVisible() {
        let fixture = PoolMainModelFixture()
        let models = fixture.factory.buildNetworkInfoViewModels(networkInfo: StakingPoolNetworkInfo(
            minJoinBond: 0, minCreateBond: nil, existingPoolsCount: 0,
            possiblePoolsCount: nil, maxMembersInPool: nil, maxPoolsMembers: nil
        ), chainAsset: fixture.asset).map { $0.value(for: fixture.locale) }
        XCTAssertEqual(models.count, 2); XCTAssertTrue(models[0].value.contains("0"))
        XCTAssertEqual(models[1].value, "0")
    }

    func testOpenPoolWithoutValidatorsInvitesSelection() throws {
        guard case .validatorsNotSelected = try PoolMainModelFixture().model().status else {
            return XCTFail("Open pool without nomination must invite validator selection")
        }
    }

    func testOpenNominatedPoolHasCurrentActiveEra() throws {
        guard case let .active(era) = try PoolMainModelFixture().model(nominated: true).status else {
            return XCTFail("Nominated open pool must be active")
        }
        XCTAssertEqual(era, 7)
    }

    func testBlockedPoolIsInactiveEvenWithNomination() throws {
        guard case let .inactive(era) = try PoolMainModelFixture().model(state: "Blocked", nominated: true)
            .status else {
            return XCTFail("Blocked pool must be inactive")
        }
        XCTAssertEqual(era, 7)
    }

    func testDestroyingPoolIsInactive() throws {
        guard case .inactive = try PoolMainModelFixture().model(state: "Destroying").status else {
            return XCTFail("Destroying pool must be inactive")
        }
    }

    func testUnknownEraDoesNotInventActiveStatus() throws {
        guard case .undefined = try PoolMainModelFixture().model(era: nil, nominated: true).status else {
            return XCTFail("Missing era must remain unknown")
        }
    }

    func testStakeAndPendingRewardUseAssetPrecision() throws {
        let model = try PoolMainModelFixture().model()
        XCTAssertTrue(model.totalStakedAmount.contains("12.34"))
        XCTAssertTrue(model.totalRewardAmount.contains("0.56"))
        XCTAssertFalse(model.hasPrice); XCTAssertFalse(model.rewardViewTitle.isEmpty)
    }

    func testZeroPendingRewardIsRenderedAsZero() throws {
        XCTAssertTrue(try PoolMainModelFixture().model(pending: 0).totalRewardAmount.contains("0"))
    }

    func testMatureAndFutureUnlocksStaySeparateAtBoundaryEra() throws {
        let model = try PoolMainModelFixture().model()
        XCTAssertTrue(model.redeemableViewModel?.value?.contains("3") == true)
        XCTAssertTrue(model.unstakingViewModel?.value?.contains("4") == true)
    }

    func testUnknownEraDoesNotInventUnlockAvailability() throws {
        let model = try PoolMainModelFixture().model(era: nil)
        XCTAssertNil(model.redeemableViewModel); XCTAssertNil(model.unstakingViewModel)
    }
}
