import XCTest
@testable import fearless

final class PayoutRewardBoundaryTests: XCTestCase {
    func testNominatorRewardUsesPointsCommissionAndStakeShares() throws {
        let result = try XCTUnwrap(PayoutOperationFixture().calculate())
        // 100 tokens ×25/100 points ×80% after commission ×200/400 stake.
        XCTAssertEqual(result.reward, 10)
        XCTAssertEqual(result.era, 7)
        XCTAssertEqual(result.identity?.name, "Validator")
    }

    func testValidatorRewardAddsCommissionAndOwnStakeShare() throws {
        let result = try XCTUnwrap(PayoutOperationFixture().calculate(nominator: false))
        // 25 tokens ×20% commission +25 tokens ×80% ×100/400 own stake.
        XCTAssertEqual(result.reward, 10)
    }

    func testMissingRewardEraIsUnavailableForBothRoles() throws {
        let fixture = try PayoutOperationFixture()
        for nominator in [true, false] {
            XCTAssertNil(try fixture.calculate(nominator: nominator, values: PayoutValues(totalReward: nil)))
        }
    }

    func testUnrelatedNominatorCannotReceiveValidatorPayout() throws {
        XCTAssertNil(try PayoutOperationFixture().calculate(values: PayoutValues(nominated: false)))
    }

    func testZeroPointsCannotPublishNaNReward() throws {
        let fixture = try PayoutOperationFixture()
        for nominator in [true, false] {
            let payout = try fixture.calculate(
                nominator: nominator,
                values: PayoutValues(totalPoints: 0, validatorPoints: 0)
            )
            XCTAssertNil(payout)
        }
    }

    func testZeroExposureCannotPublishNaNReward() throws {
        let fixture = try PayoutOperationFixture()
        for nominator in [true, false] {
            XCTAssertNil(
                try fixture
                    .calculate(nominator: nominator, values: PayoutValues(totalStake: 0, ownStake: 0))
            )
        }
    }

    func testFullCommissionLeavesNoNominatorReward() throws {
        XCTAssertEqual(
            try PayoutOperationFixture().calculate(values: PayoutValues(commission: 1_000_000_000))?.reward,
            0
        )
    }

    func testFullCommissionPaysEntireValidatorPortion() throws {
        XCTAssertEqual(
            try PayoutOperationFixture()
                .calculate(nominator: false, values: PayoutValues(commission: 1_000_000_000))?.reward,
            25
        )
    }

    func testZeroCommissionDistributesOnlyStakeShare() throws {
        let fixture = try PayoutOperationFixture()
        XCTAssertEqual(
            try fixture.calculate(values: PayoutValues(commission: 0))?.reward,
            Decimal(string: "12.5")
        )
        XCTAssertEqual(
            try fixture.calculate(nominator: false, values: PayoutValues(commission: 0))?.reward,
            Decimal(string: "6.25")
        )
    }

    func testZeroRewardRemainsFiniteZero() throws {
        let fixture = try PayoutOperationFixture()
        for nominator in [true, false] {
            XCTAssertEqual(
                try fixture.calculate(nominator: nominator, values: PayoutValues(totalReward: 0))?.reward,
                0
            )
        }
    }

    func testZeroValidatorPointsRemainsFiniteZero() throws {
        let fixture = try PayoutOperationFixture()
        for nominator in [true, false] {
            XCTAssertEqual(
                try fixture.calculate(nominator: nominator, values: PayoutValues(validatorPoints: 0))?.reward,
                0
            )
        }
    }
}
