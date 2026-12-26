import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AccountConfirmScreenInteractionTests: XCTestCase {
    func testNibLoadsPresenterOnceWithTheActualView() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.loads, 1)
        XCTAssertTrue(fixture.output.loadedView === fixture.view)
        XCTAssertTrue(fixture.wordButtons.isEmpty)
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
    }

    func testWordsDeliveredDuringPresenterLoadAreVisibleAndInitiallyUnconfirmed() throws {
        let fixture = try AccountConfirmScreenFixture(initialWords: ["alpha", "beta", "gamma"])
        XCTAssertEqual(fixture.displayedWords, ["alpha", "beta", "gamma"])
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }

    func testContinueStaysDisabledUntilEveryWordIsSelected() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta", "gamma"])
        let buttons = try fixture.buttons(count: 3)
        fixture.select(buttons[0])
        fixture.select(buttons[1])
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        fixture.select(buttons[2])
        XCTAssertTrue(try fixture.action("actionNext").isEnabled)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }

    func testContinueDeliversTheUsersSelectionOrder() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta", "gamma"])
        let buttons = try fixture.buttons(count: 3)
        [buttons[2], buttons[0], buttons[1]].forEach(fixture.select)
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [["gamma", "alpha", "beta"]])
    }

    func testEqualWordsRemainDistinctSelections() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta", "alpha"])
        let buttons = try fixture.buttons(count: 3)
        XCTAssertEqual(buttons.count, 3)
        XCTAssertFalse(buttons[0] === buttons[2])
        [buttons[2], buttons[0], buttons[1]].forEach(fixture.select)
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [["alpha", "alpha", "beta"]])
    }

    func testRemovingASelectedWordDisablesContinueAndReselectingAppendsIt() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta", "gamma"])
        let buttons = try fixture.buttons(count: 3)
        buttons.forEach(fixture.select)
        XCTAssertTrue(try fixture.action("actionNext").isEnabled)
        fixture.select(buttons[1])
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        fixture.select(buttons[1])
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [["alpha", "gamma", "beta"]])
    }

    func testReplacementWordsRemoveBothPendingAndSelectedOldControls() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta"])
        let old = try fixture.buttons(count: 2)
        fixture.select(old[0])
        fixture.show(["delta", "epsilon"])
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
        XCTAssertEqual(fixture.displayedWords, ["delta", "epsilon"])
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        fixture.wordButtons.forEach(fixture.select)
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [["delta", "epsilon"]])
    }

    func testEmptyReplacementClearsSelectionAndDisablesContinue() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha"])
        fixture.wordButtons.forEach(fixture.select)
        XCTAssertTrue(try fixture.action("actionNext").isEnabled)
        fixture.show([])
        XCTAssertTrue(fixture.wordButtons.isEmpty)
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }

    func testResetButtonRequestsFreshWordsWithoutConfirmingOrSkipping() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta"])
        fixture.select(try XCTUnwrap(fixture.wordButtons.first))
        let reset = try XCTUnwrap(fixture.view.navigationItem.rightBarButtonItem?.customView as? UIButton)
        reset.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.resets, 1)
        XCTAssertEqual(fixture.output.skips, 0)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }

    func testOptionalSkipButtonInvokesOnlySkip() throws {
        let fixture = try AccountConfirmScreenFixture(skip: true)
        fixture.show(["alpha", "beta"])
        let skip = try fixture.action("actionSkip")
        XCTAssertEqual(skip.imageWithTitleView?.title, "Skip en")
        XCTAssertTrue(skip.isEnabled)
        skip.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.skips, 1)
        XCTAssertEqual(fixture.output.resets, 0)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }

    func testNoSkipControlIsCreatedWhenTheFlowDoesNotOfferSkipping() throws {
        let fixture = try AccountConfirmScreenFixture()
        XCTAssertEqual(fixture.descendants(TriangularedButton.self).count, 1)
        XCTAssertEqual(try fixture.action("actionNext").imageWithTitleView?.title, "Proceed en")
    }

    func testFailedConfirmationReplacesWordsAndResetsContinue() async throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta"])
        let old = try fixture.buttons(count: 2)
        old.forEach(fixture.select)
        XCTAssertTrue(try fixture.action("actionNext").isEnabled)
        fixture.view.didReceive(words: ["delta", "epsilon"], afterConfirmationFail: true)
        let replaced = expectation(
            for: NSPredicate { _, _ in fixture.displayedWords == ["delta", "epsilon"] },
            evaluatedWith: nil
        )
        await fulfillment(of: [replaced], timeout: 2)
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
        XCTAssertTrue(fixture.output.confirmations.isEmpty)
    }
}
