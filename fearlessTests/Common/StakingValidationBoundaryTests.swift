import XCTest
@testable import fearless

final class StakingValidationBoundaryTests: XCTestCase {
    func testUnbondAcceptsAnExactBalanceAndRejectsExcess() {
        let fixture = StakingValidatorFixture()
        for (amount, expected) in [(Decimal(4), nil), (5, nil), (6, "error")] {
            fixture.check(
                fixture.factory.canUnbond(amount: amount, bonded: 5, locale: fixture.locale),
                expected
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testUnbondRequiresBothAmountAndBondedBalance() {
        let fixture = StakingValidatorFixture()
        for (amount, balance): (Decimal?, Decimal?) in [(nil, 5), (5, nil), (nil, nil)] {
            fixture.check(
                fixture.factory.canUnbond(amount: amount, bonded: balance, locale: fixture.locale),
                "error"
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 3)
    }

    func testRebondAcceptsExactUnlockingAndRejectsExcess() {
        let fixture = StakingValidatorFixture()
        for (amount, expected) in [(Decimal(4), nil), (5, nil), (6, "error")] {
            fixture.check(
                fixture.factory.canRebond(amount: amount, unbonding: 5, locale: fixture.locale),
                expected
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testRebondRequiresBothInputs() {
        let fixture = StakingValidatorFixture()
        for (amount, balance): (Decimal?, Decimal?) in [(nil, 5), (5, nil), (nil, nil)] {
            fixture.check(
                fixture.factory.canRebond(amount: amount, unbonding: balance, locale: fixture.locale),
                "error"
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 3)
    }

    func testMissingControllerNamesTheRequiredAddress() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory.has(controller: nil, for: "needed-controller", locale: fixture.locale),
            "error"
        )
        XCTAssertTrue(fixture.presenter.messages.last?.contains("needed-controller") == true)
        fixture.check(
            fixture.factory
                .has(controller: fixture.account(), for: "needed-controller", locale: fixture.locale),
            nil
        )
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testMissingStashNamesTheRequiredAddress() {
        let fixture = StakingValidatorFixture()
        fixture.check(fixture.factory.has(stash: nil, for: "needed-stash", locale: fixture.locale), "error")
        XCTAssertTrue(fixture.presenter.messages.last?.contains("needed-stash") == true)
        fixture.check(
            fixture.factory.has(stash: fixture.account(), for: "needed-stash", locale: fixture.locale),
            nil
        )
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testUnbondingRequestLimitIsExclusive() {
        let fixture = StakingValidatorFixture()
        let limit = SubstrateConstants.maxUnbondingRequests
        for (count, expected) in [(0, nil), (limit - 1, nil), (limit, "error"), (limit + 1, "error")] {
            fixture.check(fixture.factory.unbondingsLimitNotReached(count, locale: fixture.locale), expected)
        }
        fixture.check(fixture.factory.unbondingsLimitNotReached(nil, locale: fixture.locale), "error")
        XCTAssertEqual(fixture.presenter.messages.count, 3)
    }

    func testRewardStrictlyAboveFeeDoesNotWarn() {
        let fixture = StakingValidatorFixture()
        fixture.check(fixture.factory.rewardIsHigherThanFee(reward: 2, fee: 1, locale: fixture.locale), nil)
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
    }

    func testRewardEqualOrBelowFeeWarnsAndRequiresAcknowledgement() throws {
        let fixture = StakingValidatorFixture()
        for reward in [Decimal(0), 1] {
            fixture.check(
                fixture.factory.rewardIsHigherThanFee(reward: reward, fee: 1, locale: fixture.locale),
                "warning"
            )
        }
        XCTAssertEqual(fixture.delegate.completions, 0)
        try XCTUnwrap(fixture.presenter.actions.first?.handler)()
        XCTAssertEqual(fixture.delegate.completions, 1)
    }

    func testMissingRewardOrFeeDoesNotSilentlyPass() {
        let fixture = StakingValidatorFixture()
        for (reward, fee): (Decimal?, Decimal?) in [(nil, 1), (1, nil), (nil, nil)] {
            fixture.check(
                fixture.factory.rewardIsHigherThanFee(reward: reward, fee: fee, locale: fixture.locale),
                "warning"
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 3)
    }

    func testControllerBalanceWarnsForZeroAndMissing() throws {
        let fixture = StakingValidatorFixture()
        for value: Decimal? in [nil, 0] {
            fixture.check(
                fixture.factory.controllerBalanceIsNotZero(value, locale: fixture.locale),
                "warning"
            )
        }
        fixture.check(fixture.factory.controllerBalanceIsNotZero(1, locale: fixture.locale), nil)
        XCTAssertEqual(fixture.presenter.messages.count, 2)
        try XCTUnwrap(fixture.presenter.actions.first?.handler)()
        XCTAssertEqual(fixture.delegate.completions, 1)
    }

    func testStashSurvivalAcceptsExactExistentialRemainder() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .stashIsNotKilledAfterUnbonding(
                    amount: 4,
                    bonded: 5,
                    minimumAmount: 1,
                    locale: fixture.locale
                ),
            nil
        )
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
    }

    func testStashSurvivalWarningNeedsExplicitConfirmation() throws {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .stashIsNotKilledAfterUnbonding(
                    amount: 5,
                    bonded: 5,
                    minimumAmount: 1,
                    locale: fixture.locale
                ),
            "warning"
        )
        XCTAssertEqual(fixture.delegate.completions, 0)
        try XCTUnwrap(fixture.presenter.actions.first?.handler)()
        XCTAssertEqual(fixture.delegate.completions, 1)
    }

    func testStashSurvivalRequiresAllInputs() {
        let fixture = StakingValidatorFixture()
        for values: [Decimal?] in [[nil, 5, 1], [1, nil, 1], [1, 5, nil]] {
            fixture.check(
                fixture.factory
                    .stashIsNotKilledAfterUnbonding(
                        amount: values[0],
                        bonded: values[1],
                        minimumAmount: values[2],
                        locale: fixture.locale
                    ),
                "warning"
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 3)
    }

    func testRedeemableBoundaryUsesUnlockingEraInclusively() throws {
        let fixture = StakingValidatorFixture()
        let balance = RelayBalanceFixture()
        try balance.load(active: 100, unlocking: [(100, 3)])
        let ledger = try XCTUnwrap(balance.state.stakingLedger)
        fixture.check(
            fixture.factory.hasRedeemable(stakingLedger: ledger, in: 2, locale: fixture.locale),
            "error"
        )
        fixture.check(
            fixture.factory.hasRedeemable(stakingLedger: ledger, in: 3, locale: fixture.locale),
            nil
        )
        fixture.check(
            fixture.factory.hasRedeemable(stakingLedger: ledger, in: 4, locale: fixture.locale),
            nil
        )
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testMissingLedgerOrEraBlocksRedemption() throws {
        let fixture = StakingValidatorFixture()
        let balance = RelayBalanceFixture()
        try balance.load(active: 100, unlocking: [(100, 3)])
        fixture.check(
            fixture.factory.hasRedeemable(stakingLedger: nil, in: 3, locale: fixture.locale),
            "error"
        )
        fixture.check(
            fixture.factory.hasRedeemable(
                stakingLedger: balance.state.stakingLedger,
                in: nil,
                locale: fixture.locale
            ),
            "error"
        )
        XCTAssertEqual(fixture.presenter.messages.count, 2)
    }

    func testExistingLedgerBlocksControllerReuse() throws {
        let fixture = StakingValidatorFixture()
        let balance = RelayBalanceFixture()
        try balance.load(active: 100, unlocking: [])
        fixture.check(fixture.factory.ledgerNotExist(stakingLedger: nil, locale: fixture.locale), nil)
        fixture.check(
            fixture.factory.ledgerNotExist(
                stakingLedger: balance.state.stakingLedger,
                locale: fixture.locale
            ),
            "error"
        )
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }
}
