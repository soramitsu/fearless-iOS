import Foundation
import XCTest
@testable import fearless

final class CustomRelaySelectionTests: XCTestCase {
    let fixture = CustomValidatorFixture()

    func testSelectionRequiresRenderedModelAndKnownAddress() throws {
        let state = fixture.relayState([fixture.relay("A")])
        state.changeValidatorSelection(address: "A")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        _ = try fixture.render(state)
        state.changeValidatorSelection(address: "missing")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertEqual(fixture.output.changed, 0)
        state.changeValidatorSelection(address: "A")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(try fixture.render(state).selectedValidatorsCount, 1)
    }

    func testSelectingThenDeselectingUpdatesSharedSelectionAndRenderedCells() throws {
        let state = fixture.relayState([fixture.relay("A")])
        _ = try fixture.render(state)
        state.changeValidatorSelection(address: "A")
        let selected = try fixture.render(state)
        XCTAssertEqual(selected.sections.flatMap(\.cells).filter(\.isSelected).map(\.address), ["A"])
        state.changeValidatorSelection(address: "A")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertEqual(try fixture.render(state).selectedValidatorsCount, 0)
        XCTAssertEqual(fixture.output.changed, 2)
    }

    func testBlockedValidatorCannotBeSelectedButOrdinaryCandidateCan() throws {
        let state = fixture.relayState([fixture.relay("blocked", blocked: true), fixture.relay("allowed")])
        _ = try fixture.render(state)
        state.changeValidatorSelection(address: "blocked")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertEqual(fixture.output.errors.count, 1)
        state.changeValidatorSelection(address: "allowed")
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["allowed"])
        XCTAssertEqual(fixture.output.changed, 1)
    }

    func testDeselectAllClearsSharedSelectionsIncludingFilteredCandidates() {
        let hidden = fixture.relay("hidden", identity: nil)
        let state = fixture.relayState([hidden, fixture.relay("visible")], selected: [hidden])
        state.performDeselect()
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertEqual(fixture.output.changed, 1)
        XCTAssertNil(state.selectedValidatorListFlow())
    }

    func testFillRecommendedRetainsExistingOrderSkipsSelectedAndStopsAtLimit() {
        let validators = [fixture.relay("A"), fixture.relay("B"), fixture.relay("C"), fixture.relay("D")]
        let state = fixture.relayState(validators, selected: [validators[1]], recommended: validators, limit: 3)
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B", "A", "C"])
        XCTAssertEqual(fixture.output.changed, 1)
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B", "A", "C"])
        XCTAssertEqual(fixture.output.changed, 1)
    }

    func testEmptyRecommendationsDoNotEraseExistingSelection() {
        let validator = fixture.relay("A")
        let state = fixture.relayState([validator], selected: [validator])
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(fixture.output.changed, 0)
    }

    func testRemovingDisplayedSelectionIsIdempotentAndNeverSelectsItAgain() throws {
        let validator = fixture.relay("A")
        let state = fixture.relayState([validator], selected: [validator])
        _ = try fixture.render(state)
        state.remove(validator: validator)
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        _ = try fixture.render(state)
        state.remove(validator: validator)
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
    }

    func testRemovingHiddenSelectionByValuePreservesVisibleSelection() {
        let hidden = fixture.relay("hidden", identity: nil)
        let visible = fixture.relay("visible")
        let state = fixture.relayState([hidden, visible], selected: [hidden, visible])
        state.remove(validator: hidden)
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["visible"])
        XCTAssertEqual(fixture.output.changed, 1)
    }

    func testRemovingHiddenSelectionByAddressDoesNotRequireItToBeDisplayed() {
        let hidden = fixture.relay("hidden", identity: nil)
        let state = fixture.relayState([hidden], selected: [hidden])
        state.remove(validatorAddress: "hidden")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        state.remove(validatorAddress: "unknown")
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
    }

    func testSearchSelectionReplacesSharedListInReturnedOrderWithoutChangingCatalogue() {
        let validators = [fixture.relay("A"), fixture.relay("B")]
        let state = fixture.relayState(validators, selected: [validators[0]])
        state.validatorSearchDidUpdate(selectedValidatorList: [validators[1], validators[0]])
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B", "A"])
        XCTAssertEqual(state.fullValidatorList.map(\.address), ["A", "B"])
        XCTAssertEqual(fixture.output.changed, 1)
    }

    func testDetachedListenerReceivesNoSelectionOrProceedCallbacks() throws {
        let state = fixture.relayState([fixture.relay("A")])
        _ = try fixture.render(state)
        state.setStateListener(nil)
        state.changeValidatorSelection(address: "A")
        state.proceed()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(fixture.output.changed, 0)
        XCTAssertEqual(fixture.output.selectedScreens, 0)
        state.setStateListener(fixture.output)
        state.proceed()
        XCTAssertEqual(fixture.output.selectedScreens, 1)
    }
}
