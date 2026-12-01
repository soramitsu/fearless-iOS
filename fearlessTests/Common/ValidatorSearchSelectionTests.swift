import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchSelectionTests: XCTestCase {
    func testRenderedSelectionMatchesTheInitialAddresses() throws {
        try each(selected: ["addr-A"]) { fixture in
            let model = try fixture.search("")
            XCTAssertEqual(model.cellViewModels.filter(\.isSelected).map(\.address), ["addr-A"])
            XCTAssertFalse(model.differsFromInitial)
            XCTAssertTrue(fixture.output.applied.isEmpty)
        }
    }

    func testSelectingAndDeselectingTheSameRowRestoresTheInitialState() throws {
        try each { fixture in
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: 0)
            XCTAssertEqual(fixture.selected(), ["addr-A"])
            XCTAssertEqual(fixture.output.models.last?.differsFromInitial, true)
            XCTAssertEqual(fixture.output.models.last?.cellViewModels.first?.isSelected, true)
            fixture.state.changeValidatorSelection(at: 0)
            XCTAssertTrue(fixture.selected().isEmpty)
            XCTAssertEqual(fixture.output.models.last?.differsFromInitial, false)
            XCTAssertEqual(fixture.output.models.last?.cellViewModels.first?.isSelected, false)
        }
    }

    func testSelectionChangesAreNotPublishedUntilApplied() throws {
        try each { fixture in
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: 0)
            XCTAssertTrue(fixture.output.applied.isEmpty)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [["addr-A"]])
        }
    }

    func testFilteringDoesNotDiscardHiddenSelections() throws {
        try each(selected: ["other-C"]) { fixture in
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: 0)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [["other-C", "addr-A"]])
        }
    }

    func testResetKeepsPendingSelectionButDisablesOldModelInteraction() throws {
        try each { fixture in
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: 0)
            fixture.state.reset()
            fixture.state.changeValidatorSelection(at: 0)
            XCTAssertEqual(fixture.selected(), ["addr-A"])
            XCTAssertEqual(fixture.output.models.count, 1)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [["addr-A"]])
        }
    }

    func testClearingTheViewModelCannotToggleAStillFilteredRow() throws {
        try each { fixture in
            _ = try fixture.search("addr-A")
            fixture.state.updateViewModel(nil)
            fixture.state.changeValidatorSelection(at: 0)
            XCTAssertTrue(fixture.selected().isEmpty)
            XCTAssertTrue(fixture.output.models.isEmpty)
        }
    }

    func testBlockedRelayValidatorCannotBeSelected() throws {
        let fixture = ValidatorSearchFixture(.relay, blocked: true)
        _ = try fixture.search("addr-A")
        fixture.state.changeValidatorSelection(at: 0)
        XCTAssertTrue(fixture.selected().isEmpty)
        XCTAssertTrue(fixture.output.models.isEmpty)
        guard let error = fixture.output.errors.first,
              case ValidatorSearchError.validatorBlocked = error else {
            return XCTFail("Blocked-validator error was not preserved")
        }
    }

    func testInfoFlowKeepsTheAddressOfTheDisplayedValidator() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode)
            _ = try fixture.search("addr-A")
            let flow = try XCTUnwrap(fixture.state.validatorInfoFlow(index: 0))
            switch flow {
            case let .relaychain(validator, address):
                XCTAssertEqual(validator?.address, "addr-A")
                XCTAssertNil(address)
            case let .parachain(candidate):
                XCTAssertEqual(candidate.address, "addr-A")
            default: XCTFail("Unrelated staking flow")
            }
        }
    }

    func testDetachedListenerDoesNotReceiveSearchOrErrorCallbacks() throws {
        try each { fixture in
            fixture.state.setStateListener(nil)
            _ = try fixture.search("")
            fixture.receive("remote-D", 1)
            fixture.fail(NSError(domain: "search", code: 1))
            fixture.state.performFullAddressSearch(by: "missing", accountId: Data([9]))
            XCTAssertEqual(fixture.output.changed, 0)
            XCTAssertEqual(fixture.output.stopped, 0)
            XCTAssertTrue(fixture.output.errors.isEmpty)
            XCTAssertTrue(fixture.output.misses.isEmpty)
        }
    }

    private func each(
        selected: [String] = [],
        _ action: (ValidatorSearchFixture) throws -> Void
    ) throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            try action(ValidatorSearchFixture(mode, selectedAddresses: selected))
        }
    }
}
