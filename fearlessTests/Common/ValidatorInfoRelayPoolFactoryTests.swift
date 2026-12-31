import Foundation
import XCTest
@testable import fearless

final class ValidatorInfoRelayPoolFactoryTests: XCTestCase {
    func testMissingValidatorProducesNeitherScreenNorStakingRows() {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let state = fixture.state(mode, validator: nil)
            XCTAssertNil(fixture.factory(mode).buildViewModel(
                viewModelState: state, priceData: nil, locale: fixture.locale
            ))
            XCTAssertNil(fixture.factory(mode).buildStakingAmountViewModels(viewModelState: state, priceData: nil))
        }
        XCTAssertTrue(fixture.icon.addresses.isEmpty)
    }

    func testWrongFlowStateCannotBeInterpretedAsSelectedValidator() {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let state = fixture.state(mode == .relay ? .pool : .relay, validator: fixture.validator())
            XCTAssertNil(fixture.factory(mode).buildViewModel(
                viewModelState: state, priceData: nil, locale: fixture.locale
            ))
            XCTAssertNil(fixture.factory(mode).buildStakingAmountViewModels(viewModelState: state, priceData: nil))
        }
    }

    func testAccountAddressSurvivesIconFailureWithoutInventingIdentity() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: fixture.validator())
            XCTAssertEqual(model.account.address, "reviewed-validator")
            XCTAssertEqual(model.account.name, "")
            XCTAssertNil(model.account.icon)
            XCTAssertNil(model.identity)
            XCTAssertFalse(model.title.isEmpty)
        }
        XCTAssertEqual(fixture.icon.addresses, ["reviewed-validator", "reviewed-validator"])
    }

    func testFullIdentityPreservesParentNameAllContactValuesAndLinkTypes() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: fixture.validator(identity: fixture.fullIdentity()))
            XCTAssertEqual(model.account.name, "parent / child")
            XCTAssertEqual(fixture.identityValues(model), [
                "text:Reviewed Entity", "email:reviewed@example.invalid", "web:https://example.invalid",
                "twitter:reviewed", "riot:reviewed:example.invalid"
            ])
            XCTAssertTrue(try XCTUnwrap(model.identity).allSatisfy { !$0.title.isEmpty })
        }
    }

    func testNameOnlyIdentityDoesNotInventContactRows() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: fixture.validator(identity: AccountIdentity(name: "Alice")))
            XCTAssertEqual(model.account.name, "Alice")
            XCTAssertEqual(model.identity?.count, 0)
        }
    }

    func testCommissionIsARewardFractionForBothValidatorScreens() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let exposure = try fixture.exposure(fixture.model(mode, validator: fixture.validator()))
            // ElectedValidatorInfo decodes on-chain Perbill into a0...1 fraction; .05 is five percent.
            XCTAssertEqual(exposure.comission, "5.00%", "\(mode)")
            XCTAssertEqual(exposure.estimatedReward, "12.50% APY")
        }
    }

    func testRewardThresholdSelectsSmallestOfTopRewardedNominations() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let exposure = try fixture.exposure(fixture.model(mode, validator: fixture.validator()))
            XCTAssertEqual(exposure.minStakeToGetRewards?.amount, "5 TST")
            XCTAssertEqual(exposure.totalStake.amount, "20.000 TST")
            XCTAssertNil(exposure.totalStake.price)
            XCTAssertTrue(exposure.oversubscribed)
        }
    }

    func testRewardCapacityAboveCountRetainsSmallestNominationAndNoWarning() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let exposure = try fixture.exposure(fixture.model(mode, validator: fixture.validator(limit: 7)))
            XCTAssertEqual(exposure.minStakeToGetRewards?.amount, "2 TST")
            XCTAssertFalse(exposure.oversubscribed)
        }
    }

    func testZeroRewardCapacityHasNoRewardThreshold() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let exposure = try fixture.exposure(fixture.model(mode, validator: fixture.validator(limit: 0)))
            XCTAssertNil(exposure.minStakeToGetRewards)
            XCTAssertTrue(exposure.oversubscribed)
        }
    }

    func testUnknownRewardCapacityDoesNotInventAThresholdOrWarning() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let exposure = try fixture.exposure(fixture.model(mode, validator: fixture.validator(limit: nil)))
            XCTAssertNil(exposure.minStakeToGetRewards)
            XCTAssertFalse(exposure.oversubscribed)
        }
    }

    func testActiveNominationKeepsRewardEligibilityAndSlashFlag() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            for rewarded in [false, true] {
                let model = try fixture.model(mode, validator: fixture.validator(rewarded: rewarded, slashed: true))
                XCTAssertEqual(try fixture.exposure(model).myNomination?.isRewarded, rewarded)
                XCTAssertEqual(model.staking.slashed, true)
            }
        }
    }

    func testAbsentNominationDoesNotClaimPersonalRewards() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: fixture.validator())
            XCTAssertNil(try fixture.exposure(model).myNomination)
            XCTAssertEqual(model.staking.slashed, false)
        }
    }

    func testStakingRowsReconcileOwnNominatorAndTotalAmounts() throws {
        let fixture = ValidatorInfoFactoryFixture()
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let rows = try XCTUnwrap(fixture.factory(mode).buildStakingAmountViewModels(
                viewModelState: fixture.state(mode, validator: fixture.validator()), priceData: nil
            )).map { $0.value(for: fixture.locale) }
            XCTAssertEqual(rows.map(\.balance.amount), ["4.000 TST", "16.000 TST", "20.000 TST"])
            XCTAssertTrue(rows.allSatisfy { !$0.title.isEmpty && $0.balance.price == nil })
        }
    }

    func testUnelectedValidatorWithHistoricalExposureKeepsUnelectedStatusAndStakeRows() throws {
        let fixture = ValidatorInfoFactoryFixture()
        let validator = fixture.validator(elected: false)
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: validator)
            guard case let .unelected(commission) = model.staking.status else {
                XCTFail("Historical exposure does not establish current election: \(mode)")
                continue
            }
            XCTAssertEqual(commission, "5.00%")
            let rows = try XCTUnwrap(fixture.factory(mode).buildStakingAmountViewModels(
                viewModelState: fixture.state(mode, validator: validator), priceData: nil
            ))
            XCTAssertEqual(rows.map { $0.value(for: fixture.locale).balance.amount }, ["4.000 TST", "16.000 TST", "20.000 TST"])
        }
    }

    func testUnelectedValidatorWithoutExposureRetainsCommissionAndZeroRows() throws {
        let fixture = ValidatorInfoFactoryFixture()
        let validator = SelectedValidatorInfo(address: "unselected", commission: Decimal(5) / 100, elected: false)
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: validator)
            guard case let .unelected(commission) = model.staking.status else { return XCTFail("Invented election") }
            XCTAssertEqual(commission, "5.00%")
            let rows = try XCTUnwrap(fixture.factory(mode).buildStakingAmountViewModels(
                viewModelState: fixture.state(mode, validator: validator), priceData: nil
            ))
            XCTAssertEqual(rows.map { $0.value(for: fixture.locale).balance.amount }, ["0.000 TST", "0.000 TST", "0.000 TST"])
        }
    }
}
