import Foundation
import XCTest
@testable import fearless

final class CustomParachainSelectionTests: XCTestCase {
    let fixture = CustomValidatorFixture()

    func testSelectingAnotherCandidateReplacesTheSingleTarget() {
        let candidates = [fixture.candidate("A"), fixture.candidate("B")]
        let state = fixture.parachainState(candidates)
        state.changeValidatorSelection(address: "A")
        state.changeValidatorSelection(address: "B")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B"])
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testUnknownSelectionDoesNotEraseTheCurrentTargetOrNotify() {
        let candidate = fixture.candidate("A")
        let state = fixture.parachainState([candidate], selected: [candidate])
        state.changeValidatorSelection(address: "unknown")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(fixture.output.changed, 0)
    }

    func testRemovingDisplayedTargetClearsConfirmationAndCanSelectAgain() {
        let candidate = fixture.candidate("A")
        let state = fixture.parachainState([candidate], selected: [candidate])
        state.remove(validatorAddress: "A")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertNil(state.selectValidatorsConfirmFlow())
        state.changeValidatorSelection(address: "A")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertNotNil(state.selectValidatorsConfirmFlow())
    }

    func testRemovingUnselectedCandidateNeverChangesTheActualTarget() {
        let candidates = [fixture.candidate("A"), fixture.candidate("B")]
        let state = fixture.parachainState(candidates, selected: [candidates[0]])
        state.remove(validatorAddress: "B")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        state.remove(validatorAddress: "unknown")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
    }

    func testRemovingHiddenTargetDoesNotRequireClearingIdentityFilter() {
        let hidden = fixture.candidate("hidden", identity: false)
        let state = fixture.parachainState([hidden], selected: [hidden])
        XCTAssertTrue(state.filteredValidatorList.isEmpty)
        state.remove(validatorAddress: "hidden")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertNil(state.selectValidatorsConfirmFlow())
    }

    func testIdentityFilterToggleChangesRowsAndPreservesHiddenSelection() {
        let candidates = [fixture.candidate("named", apr: 2), fixture.candidate("unnamed", identity: false)]
        let state = fixture.parachainState(candidates, selected: [candidates[1]])
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named"])
        state.changeIdentityFilterValue()
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named", "unnamed"])
        state.changeIdentityFilterValue()
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named"])
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["unnamed"])
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testMinimumBondFilterToggleRestoresCandidatesAboveTheStakeBudget() throws {
        let candidates = try [fixture.candidate("available", apr: 2),
                              fixture.candidate("full", metadata: fixture.metadata(topMinimum: "2000", full: true))]
        let state = fixture.parachainState(candidates)
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["available"])
        state.changeMinBondFilterValue()
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["available", "full"])
        state.changeMinBondFilterValue()
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["available"])
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testClearFilterRestoresAllCandidatesAndWrongFlowCannotChangeIt() {
        let candidates = [fixture.candidate("named", apr: 2), fixture.candidate("unnamed", identity: false)]
        let state = fixture.parachainState(candidates)
        state.clearFilter()
        XCTAssertEqual(state.filter, .defaultFilter())
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named", "unnamed"])
        state.updateFilter(with: .relaychain(filter: .recommendedFilter()))
        XCTAssertEqual(state.filter, .defaultFilter())
        XCTAssertEqual(fixture.output.changed, 1)
        state.updateFilter(with: .parachain(filter: .recommendedFilter()))
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named"])
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testSearchReturnReplacesSelectionAndEmptyReturnClearsConfirmation() {
        let candidates = [fixture.candidate("A"), fixture.candidate("B")]
        let state = fixture.parachainState(candidates, selected: [candidates[0]])
        state.validatorSearchDidUpdate(selectedValidatorList: [candidates[1]])
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B"])
        state.validatorSearchDidUpdate(selectedValidatorList: [])
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertNil(state.selectValidatorsConfirmFlow())
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testDetachedListenerDoesNotReceiveSelectionFilterOrProceedCallbacks() {
        let state = fixture.parachainState([fixture.candidate("A")])
        state.setStateListener(nil)
        state.changeValidatorSelection(address: "A")
        state.clearFilter()
        state.proceed()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(fixture.output.changed, 0)
        XCTAssertEqual(fixture.output.confirmationScreens, 0)
        state.setStateListener(fixture.output)
        state.proceed()
        XCTAssertEqual(fixture.output.confirmationScreens, 1)
    }
}
