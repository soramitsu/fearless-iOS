import XCTest
@testable import fearless

final class StakingNominationValidationTests: XCTestCase {
    func testNominationUsesTheLargerOfRuntimeMinima() {
        let fixture = StakingValidatorFixture()
        for (existential, nominator) in [(Decimal(2), Decimal(5)), (5, 2)] {
            fixture.check(
                fixture.factory
                    .canNominate(
                        amount: 4,
                        minimalBalance: existential,
                        minNominatorBond: nominator,
                        locale: fixture.locale
                    ),
                "error"
            )
            fixture.check(
                fixture.factory
                    .canNominate(
                        amount: 5,
                        minimalBalance: existential,
                        minNominatorBond: nominator,
                        locale: fixture.locale
                    ),
                nil
            )
        }
        XCTAssertTrue(fixture.presenter.messages.allSatisfy { $0.contains("5") })
    }

    func testNominationSupportsEachOptionalRuntimeMinimum() {
        let fixture = StakingValidatorFixture()
        for (existential, nominator): (Decimal?, Decimal?) in [(nil, 5), (5, nil)] {
            fixture.check(
                fixture.factory
                    .canNominate(
                        amount: 4,
                        minimalBalance: existential,
                        minNominatorBond: nominator,
                        locale: fixture.locale
                    ),
                "error"
            )
            fixture.check(
                fixture.factory
                    .canNominate(
                        amount: 5,
                        minimalBalance: existential,
                        minNominatorBond: nominator,
                        locale: fixture.locale
                    ),
                nil
            )
        }
    }

    func testNominationWithoutRuntimeMinimumStillRequiresAnAmount() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory.canNominate(
                amount: nil,
                minimalBalance: nil,
                minNominatorBond: nil,
                locale: fixture.locale
            ),
            "error"
        )
        fixture.check(
            fixture.factory.canNominate(
                amount: 1,
                minimalBalance: nil,
                minNominatorBond: nil,
                locale: fixture.locale
            ),
            nil
        )
    }

    func testNominationErrorUsesTheRequestedLocale() {
        let fixture = StakingValidatorFixture()
        for language in ["en", "ja"] {
            fixture.check(fixture.factory.canNominate(
                amount: 1, minimalBalance: 5, minNominatorBond: nil, locale: Locale(identifier: language)
            ), "error")
            let expected = R.string.localizable.stakingSetupAmountTooLow(
                "5.000 DOT",
                preferredLanguages: [language]
            )
            XCTAssertTrue(
                fixture.presenter.messages.last?.contains(expected) == true,
                "Requested \(language); rendered alert: \(fixture.presenter.messages.last ?? "missing")"
            )
        }
    }

    func testExistingNominationIsAllowedAtCapacity() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .maxNominatorsCountNotApplied(
                    counterForNominators: 10,
                    maxNominatorsCount: 10,
                    hasExistingNomination: true,
                    locale: fixture.locale
                ),
            nil
        )
        fixture.check(
            fixture.factory
                .maxNominatorsCountNotApplied(
                    counterForNominators: 10,
                    maxNominatorsCount: 10,
                    hasExistingNomination: false,
                    locale: fixture.locale
                ),
            "error"
        )
        fixture.check(
            fixture.factory
                .maxNominatorsCountNotApplied(
                    counterForNominators: 9,
                    maxNominatorsCount: 10,
                    hasExistingNomination: false,
                    locale: fixture.locale
                ),
            nil
        )
    }

    func testOptionalNominatorCapacityDoesNotBlockLegacyChains() {
        let fixture = StakingValidatorFixture()
        for (current, maximum): (UInt32?, UInt32?) in [(nil, 10), (10, nil), (nil, nil)] {
            fixture.check(
                fixture.factory
                    .maxNominatorsCountNotApplied(
                        counterForNominators: current,
                        maxNominatorsCount: maximum,
                        hasExistingNomination: false,
                        locale: fixture.locale
                    ),
                nil
            )
        }
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
    }

    func testMinimumBondWarningIncludesTokenUnitsAndAcknowledgesAfterDismissal() throws {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory.bondAtLeastMinStaking(
                asset: fixture.asset,
                amount: 4,
                minNominatorBond: 5,
                locale: fixture.locale
            ),
            "warning"
        )
        XCTAssertTrue(fixture.presenter.warning?.text?.contains("5 DOT") == true)
        XCTAssertEqual(fixture.delegate.completions, 0)
        try XCTUnwrap(fixture.presenter.warningAction)()
        XCTAssertEqual(fixture.presenter.dismissals, 1)
        XCTAssertEqual(fixture.delegate.completions, 1)
    }

    func testExactMinimumBondPassesWithoutWarning() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory.bondAtLeastMinStaking(
                asset: fixture.asset,
                amount: 5,
                minNominatorBond: 5,
                locale: fixture.locale
            ),
            nil
        )
        XCTAssertNil(fixture.presenter.warning)
    }

    func testUnknownMinimumCannotBeAcknowledgedAsKnownMinimum() {
        let fixture = StakingValidatorFixture()
        fixture.check(
            fixture.factory
                .bondAtLeastMinStaking(
                    asset: fixture.asset,
                    amount: 5,
                    minNominatorBond: nil,
                    locale: fixture.locale
                ),
            "warning"
        )
        XCTAssertEqual(fixture.presenter.messages.count, 1)
        XCTAssertNil(fixture.presenter.warningAction)
        XCTAssertEqual(fixture.delegate.completions, 0)
    }
}
