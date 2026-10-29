import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchFactoryTests: XCTestCase {
    func testRelayCellShowsFractionalApyAndExactStakeWithWarnings() throws {
        let fixture = ValidatorSearchFixture(.relay)
        let validator = SelectedValidatorInfo(
            address: "reviewed", identity: AccountIdentity(name: "Alice"),
            stakeInfo: ValidatorStakeInfo(
                nominators: [NominatorInfo(address: "one", stake: 9), NominatorInfo(address: "two", stake: 3)],
                totalStake: 20, stakeReturn: Decimal(125) / 1000, maxNominatorsRewarded: 1
            ), hasSlashes: true
        )
        let state = ValidatorSearchRelaychainViewModelState(
            fullValidatorList: [validator], selectedValidatorList: [validator], delegate: nil
        )
        state.performSearch()
        let model = try XCTUnwrap(fixture.factory.buildViewModel(viewModelState: state, locale: fixture.models.locale))
        let cell = try XCTUnwrap(model.cellViewModels.first)
        XCTAssertEqual(cell.address, "reviewed")
        XCTAssertEqual(cell.name, "Alice")
        XCTAssertNil(cell.icon)
        XCTAssertEqual(cell.detailsAttributedString?.string, "APY 12.50%")
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("20.000 TST"))
        XCTAssertTrue(cell.shouldShowWarning)
        XCTAssertTrue(cell.shouldShowError)
        XCTAssertTrue(cell.isSelected)
    }

    func testRelayWithoutExposureDoesNotInventApyOrWarnings() throws {
        let fixture = ValidatorSearchFixture(.relay)
        let validator = SelectedValidatorInfo(address: "new")
        let state = ValidatorSearchRelaychainViewModelState(
            fullValidatorList: [validator], selectedValidatorList: [], delegate: nil
        )
        state.performSearch()
        let model = try XCTUnwrap(fixture.factory.buildViewModel(viewModelState: state, locale: fixture.models.locale))
        let cell = try XCTUnwrap(model.cellViewModels.first)
        XCTAssertNil(cell.detailsAttributedString)
        XCTAssertNil(cell.name)
        XCTAssertFalse(cell.shouldShowWarning)
        XCTAssertFalse(cell.shouldShowError)
        XCTAssertFalse(cell.isSelected)
    }

    func testParachainCellUsesAprPercentAndChainPrecision() throws {
        let fixture = ValidatorSearchFixture(.parachain)
        let candidate = try collator(metadata: SelectConfirmStateFixture().candidateMetadata(), apr: 12.5)
        let state = ValidatorSearchParachainViewModelState(
            fullValidatorList: [candidate], selectedValidatorList: [candidate], delegate: nil
        )
        state.performSearch()
        let model = try XCTUnwrap(fixture.factory.buildViewModel(viewModelState: state, locale: fixture.models.locale))
        let cell = try XCTUnwrap(model.cellViewModels.first)
        XCTAssertEqual(cell.address, "collator")
        XCTAssertEqual(cell.detailsAttributedString?.string, "APR 12.50%")
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("20.000 TST"))
        XCTAssertFalse(cell.shouldShowWarning)
        XCTAssertFalse(cell.shouldShowError)
        XCTAssertTrue(cell.isSelected)
    }

    func testParachainWithoutIndexerDataDoesNotInventAnApy() throws {
        let fixture = ValidatorSearchFixture(.parachain)
        let candidate = collator(metadata: nil, apr: nil)
        let state = ValidatorSearchParachainViewModelState(
            fullValidatorList: [candidate], selectedValidatorList: [], delegate: nil
        )
        state.performSearch()
        let model = try XCTUnwrap(fixture.factory.buildViewModel(viewModelState: state, locale: fixture.models.locale))
        let cell = try XCTUnwrap(model.cellViewModels.first)
        XCTAssertNil(cell.detailsAttributedString)
        XCTAssertFalse(cell.shouldShowWarning)
        XCTAssertFalse(cell.shouldShowError)
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("0.000 TST"))
    }

    func testFactoriesRejectAnotherStakingFlowState() {
        let relay = ValidatorSearchFixture(.relay)
        let parachain = ValidatorSearchFixture(.parachain)
        XCTAssertNil(relay.factory.buildViewModel(viewModelState: parachain.state, locale: relay.models.locale))
        XCTAssertNil(parachain.factory.buildViewModel(viewModelState: relay.state, locale: relay.models.locale))
    }

    private func collator(metadata: ParachainStakingCandidateMetadata?, apr: Double?) -> ParachainStakingCandidateInfo {
        ParachainStakingCandidateInfo(
            address: "collator", owner: Data(repeating: 3, count: 32), amount: AmountDecimal(value: 20),
            metadata: metadata, identity: nil,
            subqueryData: apr.map { SubqueryCollatorAprInfo(collatorId: "collator", apr: $0) }
        )
    }
}
