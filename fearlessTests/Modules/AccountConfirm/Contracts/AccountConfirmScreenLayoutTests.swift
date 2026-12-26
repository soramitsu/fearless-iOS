import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AccountConfirmScreenLayoutTests: XCTestCase {
    func testLocalizationBeforeLoadingDoesNotCreateAViewOrNotifyPresenter() throws {
        let fixture = try AccountConfirmScreenFixture(load: false)
        fixture.view.applyLocalization()
        XCTAssertFalse(fixture.view.isViewLoaded)
        XCTAssertEqual(fixture.output.loads, 0)
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.loads, 1)
        XCTAssertEqual(try fixture.action("actionNext").imageWithTitleView?.title, "Proceed en")
    }

    func testLocalizationUpdatesBothActionTitlesWithoutDiscardingSelection() throws {
        let fixture = try AccountConfirmScreenFixture(skip: true)
        fixture.show(["alpha", "beta"])
        let buttons = try fixture.buttons(count: 2)
        fixture.select(buttons[1])
        let french = try XCTUnwrap(LocalizationManager(localization: "fr"))
        fixture.view.localizationManager = french
        fixture.view.applyLocalization()
        XCTAssertEqual(try fixture.action("actionNext").imageWithTitleView?.title, "Proceed fr")
        XCTAssertEqual(try fixture.action("actionSkip").imageWithTitleView?.title, "Skip fr")
        XCTAssertTrue(fixture.wordButtons.elementsEqual(buttons, by: { $0 === $1 }))
        fixture.select(buttons[0])
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [["beta", "alpha"]])
    }

    func testResetControlHasALocalizedAccessibilityLabel() throws {
        let fixture = try AccountConfirmScreenFixture()
        let reset = try XCTUnwrap(fixture.view.navigationItem.rightBarButtonItem?.customView)
        XCTAssertEqual(reset.accessibilityLabel, R.string.localizable.commonReset(preferredLanguages: ["en"]))
        XCTAssertEqual(fixture.view.title, R.string.localizable.accountConfirmationTitle(preferredLanguages: ["en"]))
        let details = R.string.localizable.accountConfirmationDetails(preferredLanguages: ["en"])
        XCTAssertTrue(fixture.descendants(UILabel.self).contains { $0.text == details })
    }

    func testSelectingAndRemovingWordMovesItBetweenPlanesAndRestoresPosition() throws {
        let fixture = try AccountConfirmScreenFixture()
        fixture.show(["alpha", "beta", "gamma"])
        let button = try XCTUnwrap(fixture.wordButtons.first)
        let original = button.frame
        fixture.select(button)
        XCTAssertLessThan(button.frame.minY, original.minY)
        XCTAssertEqual(button.roundedBackgroundView?.fillColor, R.color.colorHighlightedPink())
        fixture.select(button)
        XCTAssertEqual(button.frame.minX, original.minX, accuracy: 0.5)
        XCTAssertEqual(button.frame.minY, original.minY, accuracy: 0.5)
        XCTAssertEqual(button.roundedBackgroundView?.fillColor, R.color.colorPink())
        XCTAssertFalse(try fixture.action("actionNext").isEnabled)
    }

    func testTwentyFourWordControlsWrapWithoutOverlap() throws {
        let fixture = try AccountConfirmScreenFixture()
        let words = Array(repeating: ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot"], count: 4).flatMap { $0 }
        fixture.show(words)
        let buttons = fixture.wordButtons
        XCTAssertEqual(buttons.count, words.count)
        XCTAssertGreaterThan(Set(buttons.map { Int($0.frame.midY.rounded()) }).count, 1)
        for (index, button) in buttons.enumerated() {
            XCTAssertGreaterThan(button.frame.width, 0)
            XCTAssertGreaterThan(button.frame.height, 0)
            XCTAssertGreaterThanOrEqual(button.frame.minX, 0)
            XCTAssertLessThanOrEqual(button.frame.maxX, try XCTUnwrap(button.superview).bounds.width + 0.5)
            for other in buttons.dropFirst(index + 1) {
                XCTAssertFalse(button.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame))
            }
        }
        buttons.forEach(fixture.select)
        XCTAssertTrue(try fixture.action("actionNext").isEnabled)
        try fixture.action("actionNext").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirmations, [words])
    }

    func testSkipButtonIsAboveContinueAndDoesNotOverlapIt() throws {
        let fixture = try AccountConfirmScreenFixture(skip: true)
        let skip = try fixture.action("actionSkip")
        let next = try fixture.action("actionNext")
        XCTAssertTrue(skip.superview === next.superview)
        XCTAssertGreaterThan(skip.frame.height, 0)
        XCTAssertLessThan(skip.frame.maxY, next.frame.minY)
        XCTAssertEqual(skip.frame.width, next.frame.width, accuracy: 0.5)
    }
}
