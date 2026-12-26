import Foundation
import XCTest
@testable import fearless

final class CustomValidatorCapacityReviewTests: XCTestCase {
    func testOverLimitSelectionDoesNotTrapOrLoseTargetsWhenFillingRecommendations() {
        let fixture = CustomValidatorFixture()
        let validators = [fixture.relay("A"), fixture.relay("B"), fixture.relay("C")]
        let state = fixture.relayState(
            validators,
            selected: Array(validators.prefix(2)),
            recommended: validators,
            limit: 1
        )
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A", "B"])
        XCTAssertEqual(fixture.output.changed, 0)
    }

    func testZeroCapacityKeepsAnExistingSelectionWithoutAttemptingANegativePrefix() {
        let fixture = CustomValidatorFixture()
        let validators = [fixture.relay("A"), fixture.relay("B")]
        let state = fixture.relayState(validators, selected: [validators[0]], recommended: validators, limit: 0)
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["A"])
        XCTAssertEqual(fixture.output.changed, 0)
    }

    func testInvalidNegativeCapacityCannotAddRecommendedTargets() {
        let fixture = CustomValidatorFixture()
        let validators = [fixture.relay("A")]
        let state = fixture.relayState(validators, recommended: validators, limit: Int.min)
        state.fillWithRecommended()
        XCTAssertTrue(state.selectedValidatorList.items.isEmpty)
        XCTAssertEqual(fixture.output.changed, 0)
    }

    func testOneRemainingSlotStillAddsOnlyTheFirstUnselectedRecommendation() {
        let fixture = CustomValidatorFixture()
        let validators = [fixture.relay("A"), fixture.relay("B"), fixture.relay("C")]
        let state = fixture.relayState(validators, selected: [validators[1]], recommended: validators, limit: 2)
        state.fillWithRecommended()
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["B", "A"])
        XCTAssertEqual(fixture.output.changed, 1)
    }
}
