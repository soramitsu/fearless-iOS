import XCTest
@testable import fearless

final class StakingPoolValidationTests: XCTestCase {
    func testPoolNameRequiresExplicitCompletion() {
        let fixture = StakingValidatorFixture()
        for complete: Bool? in [nil, false] {
            fixture.check(fixture.factory.createPoolName(complite: complete, locale: fixture.locale), "error")
        }
        fixture.check(fixture.factory.createPoolName(complite: true, locale: fixture.locale), nil)
        XCTAssertEqual(fixture.presenter.messages.count, 2)
    }

    func testPoolRootUnbondPreservesItsMinimumAtExactBoundary() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .stakingPoolRootCanUnbond(
                    amount: 4,
                    bonded: 5,
                    minimalRootBond: 1,
                    locale: fixture.locale,
                    asset: fixture.asset
                ),
            nil
        )
        fixture.check(
            fixture.factory
                .stakingPoolRootCanUnbond(
                    amount: 5,
                    bonded: 5,
                    minimalRootBond: 1,
                    locale: fixture.locale,
                    asset: fixture.asset
                ),
            "error"
        )
        XCTAssertTrue(fixture.presenter.messages.last?.contains("1 DOT") == true)
        XCTAssertEqual(fixture.presenter.actions.count, 1)
    }

    func testPoolCapacityRequiresKnownCountsAndAnAvailableSlot() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .poolsLimitNotReached(existingPoolsCount: 0, maximumPoolsCount: 1, locale: fixture.locale),
            nil
        )
        for (current, maximum): (UInt32?, UInt32?) in [(1, 1), (2, 1), (nil, 1), (1, nil)] {
            fixture.check(
                fixture.factory
                    .poolsLimitNotReached(
                        existingPoolsCount: current,
                        maximumPoolsCount: maximum,
                        locale: fixture.locale
                    ),
                "error"
            )
        }
        XCTAssertEqual(fixture.presenter.messages.count, 4)
    }

    func testControllerAddressComparisonDistinguishesSameAndDifferentAccounts() throws {
        let fixture = StakingValidatorFixture()
        let account = fixture.account()
        let address = try XCTUnwrap(account.toAddress())
        fixture.check(
            fixture.factory
                .isNotAlreadyController(
                    stashItem: StashItem(stash: "stash", controller: address),
                    chosenAccount: account,
                    locale: fixture.locale
                ),
            "error"
        )
        fixture.check(
            fixture.factory
                .isNotAlreadyController(
                    stashItem: StashItem(stash: "stash", controller: "other"),
                    chosenAccount: account,
                    locale: fixture.locale
                ),
            nil
        )
        fixture.check(
            fixture.factory.isNotAlreadyController(
                stashItem: nil,
                chosenAccount: account,
                locale: fixture.locale
            ),
            nil
        )
    }

    func testValidatorsRemainBlockingWithoutAPresentationView() {
        let fixture = StakingValidatorFixture()
        fixture.factory.view = nil
        fixture.check(fixture.factory.canUnbond(amount: 2, bonded: 1, locale: fixture.locale), "error")
        fixture.check(
            fixture.factory.rewardIsHigherThanFee(reward: 1, fee: 2, locale: fixture.locale),
            "warning"
        )
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
        XCTAssertEqual(fixture.delegate.completions, 0)
    }
}
