import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class BalanceLocksFactoryCoverageTests: XCTestCase {
    func testStakingRowsKeepSeparateTokenAmounts() throws {
        let factory = makeFactory()
        let model = try XCTUnwrap(factory.buildStakingLocksViewModel(
            stakingLocks: StakingLocks(staked: 1, unstaking: 2, redeemable: 3, claimable: nil), priceData: nil
        ))
        XCTAssertEqual(amount(model.stakedViewModel), "1 TOK")
        XCTAssertEqual(amount(model.unstakingViewModel), "2 TOK")
        XCTAssertEqual(amount(model.redeemableViewModel), "3 TOK")
    }

    func testMissingStakingLocksResolveToZeroRows() throws {
        let model = try XCTUnwrap(makeFactory().buildStakingLocksViewModel(stakingLocks: nil, priceData: nil))
        XCTAssertEqual(amount(model.stakedViewModel), "0 TOK")
        XCTAssertEqual(amount(model.unstakingViewModel), "0 TOK")
        XCTAssertEqual(amount(model.redeemableViewModel), "0 TOK")
    }

    func testPoolRowsIncludeClaimableRewards() throws {
        let model = try XCTUnwrap(makeFactory().buildNominationPoolLocksViewModel(
            nominationPoolLocks: StakingLocks(staked: 4, unstaking: 5, redeemable: 6, claimable: 7),
            priceData: nil
        ))
        XCTAssertEqual(amount(model.stakedViewModel), "4 TOK")
        XCTAssertEqual(amount(model.unstakingViewModel), "5 TOK")
        XCTAssertEqual(amount(model.redeemableViewModel), "6 TOK")
        XCTAssertEqual(amount(model.claimableViewModel), "7 TOK")
    }

    func testMissingPoolLocksResolveToZeroIncludingClaimable() throws {
        let model = try XCTUnwrap(makeFactory().buildNominationPoolLocksViewModel(
            nominationPoolLocks: nil,
            priceData: nil
        ))
        XCTAssertEqual(amount(model.stakedViewModel), "0 TOK")
        XCTAssertEqual(amount(model.unstakingViewModel), "0 TOK")
        XCTAssertEqual(amount(model.redeemableViewModel), "0 TOK")
        XCTAssertEqual(amount(model.claimableViewModel), "0 TOK")
    }

    func testLockValuesAreAlreadyHumanUnitsAndNotRescaled() {
        let factory = makeFactory()
        let value = Decimal(string: "1.23") ?? 0
        let models = [
            factory.buildGovernanceLocksViewModel(governanceLocks: value, priceData: nil),
            factory.buildCrowdloanLocksViewModel(crowdloanLocks: value, priceData: nil),
            factory.buildVestingLocksViewModel(vestingLocks: value, priceData: nil),
            factory.buildAssetFrozenViewModel(assetFrozen: value, priceData: nil),
            factory.buildAssetBlockedViewModel(assetBlocked: value, priceData: nil)
        ]
        XCTAssertEqual(models.map(amount), Array(repeating: "1.23 TOK", count: 5))
    }

    func testMissingSimpleLocksDisplayZeroRatherThanRetainOldValues() {
        let factory = makeFactory()
        let models = [
            factory.buildGovernanceLocksViewModel(governanceLocks: nil, priceData: nil),
            factory.buildCrowdloanLocksViewModel(crowdloanLocks: nil, priceData: nil),
            factory.buildVestingLocksViewModel(vestingLocks: nil, priceData: nil),
            factory.buildAssetFrozenViewModel(assetFrozen: nil, priceData: nil),
            factory.buildAssetBlockedViewModel(assetBlocked: nil, priceData: nil)
        ]
        XCTAssertEqual(models.map(amount), Array(repeating: "0 TOK", count: 5))
    }

    func testTotalIncludesEveryLockCategoryAndPoolClaimableAmountOnce() {
        let model = makeFactory().buildTotalLocksViewModel(
            stakingLocks: StakingLocks(staked: 1, unstaking: 2, redeemable: 3, claimable: nil),
            nominationPoolLocks: StakingLocks(staked: 4, unstaking: 5, redeemable: 6, claimable: 7),
            governanceLocks: 8, crowdloanLocks: 9, vestingLocks: 10, priceData: nil
        )
        XCTAssertEqual(amount(model), "55 TOK")
    }

    func testUnknownTotalComponentsDoNotEraseKnownAmounts() {
        let model = makeFactory().buildTotalLocksViewModel(
            stakingLocks: nil, nominationPoolLocks: nil, governanceLocks: 8,
            crowdloanLocks: nil, vestingLocks: 2, priceData: nil
        )
        XCTAssertEqual(amount(model), "10 TOK")
    }

    func testPriceIsAppliedOnceAndMissingPriceRemainsUnavailable() throws {
        let price = PriceData(
            currencyId: "USD",
            priceId: "TOK",
            price: "2",
            fiatDayChange: nil,
            coingeckoPriceId: nil
        )
        let factory = makeFactory()
        let priced = try XCTUnwrap(factory.buildGovernanceLocksViewModel(
            governanceLocks: 3,
            priceData: price
        ))
        .value(for: Locale(identifier: "en"))
        let unpriced = try XCTUnwrap(factory.buildGovernanceLocksViewModel(
            governanceLocks: 3,
            priceData: nil
        ))
        .value(for: Locale(identifier: "en"))
        XCTAssertEqual(priced.amount, "3 TOK")
        XCTAssertTrue(priced.price?.contains("6") == true)
        XCTAssertNil(unpriced.price)
    }

    func testLiquidityPoolPlaceholderDoesNotInventALockedAmount() {
        XCTAssertNil(makeFactory().buildLiquidityPoolLocksViewModel())
    }

    private func amount(_ resource: LocalizableResource<BalanceViewModelProtocol>?) -> String? {
        resource?.value(for: Locale(identifier: "en")).amount
    }

    private func makeFactory() -> BalanceLockDetailViewModelFactoryDefault {
        let asset = SendPresenterFixture.chainAsset(chainId: "relay", symbol: "TOK", precision: 2)
        return BalanceLockDetailViewModelFactoryDefault(
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.asset.displayInfo,
                selectedMetaAccount: AccountGenerator.generateMetaAccount()
            ), chainAsset: asset
        )
    }
}
