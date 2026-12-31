import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class CustomValidatorControllerLifecycleTests: XCTestCase {
    func testZeroSelectionsDisableContinueInteraction() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(selected: 0))
        XCTAssertFalse(fixture.view.rootView.proceedButton.isEnabled)
        XCTAssertEqual(fixture.buttonTitle, R.string.localizable.stakingCustomProceedButtonDisabledTitle(
            16, preferredLanguages: ["en"]
        ))
    }

    func testRemovingFinalSelectionDisablesPreviouslyEnabledContinue() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        XCTAssertTrue(fixture.view.rootView.proceedButton.isEnabled)
        fixture.show(CustomValidatorControllerFixture.model(selected: 0))
        XCTAssertFalse(fixture.view.rootView.proceedButton.isEnabled)
        XCTAssertEqual(fixture.buttonTitle, R.string.localizable.stakingCustomProceedButtonDisabledTitle(
            16, preferredLanguages: ["en"]
        ))
    }

    func testSelectingAfterEmptyStateEnablesContinueWithCurrentCountAndLimit() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(selected: 0, limit: 8))
        fixture.show(CustomValidatorControllerFixture.model(selected: 3, limit: 8))
        XCTAssertTrue(fixture.view.rootView.proceedButton.isEnabled)
        XCTAssertEqual(fixture.buttonTitle, R.string.localizable.stakingCustomProceedButtonEnabledTitle(
            3, 8, preferredLanguages: ["en"]
        ))
    }

    func testParachainSuppliedContinueTitleAndScreenTitleArePreserved() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(
            selected: 1, limit: nil, proceedTitle: "Stake with this collator", title: "Collators"
        ))
        XCTAssertEqual(fixture.buttonTitle, "Stake with this collator")
        XCTAssertEqual(fixture.view.title, "Collators")
        fixture.view.rootView.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.proceeds, 1)
    }

    func testCustomContinueTitleDoesNotOverrideZeroSelectionSafety() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(
            selected: 0, limit: nil, proceedTitle: "Stake with selected", title: "Collators"
        ))
        XCTAssertEqual(fixture.buttonTitle, "Stake with selected")
        XCTAssertFalse(fixture.view.rootView.proceedButton.isEnabled)
    }

    func testLocalizationReapplicationUsesCurrentSelectionCountAndLimit() throws {
        let fixture = try CustomValidatorControllerFixture(language: "ja")
        fixture.show(CustomValidatorControllerFixture.model(selected: 5, limit: 12))
        fixture.view.applyLocalization()
        XCTAssertEqual(fixture.buttonTitle, R.string.localizable.stakingCustomProceedButtonEnabledTitle(
            5, 12, preferredLanguages: ["ja"]
        ))
        XCTAssertTrue(fixture.view.rootView.proceedButton.isEnabled)
        XCTAssertEqual(fixture.presenter.setups, 1)
    }

    func testRetainedSearchControlDoesNotKeepReleasedControllerAlive() throws {
        let presenter = CustomValidatorControllerProbe()
        var controller: CustomValidatorListViewController? = try CustomValidatorListViewController(
            presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        weak var weakController = controller
        controller?.loadViewIfNeeded()
        let search = try XCTUnwrap(controller).rootView.searchTextField
        search.textField.text = "alive"; search.textFieldDidChange()
        XCTAssertEqual(presenter.searches, ["alive"])
        controller = nil
        XCTAssertNil(weakController)
        search.textField.text = "after release"; search.textFieldDidChange()
        XCTAssertEqual(presenter.searches, ["alive"])
    }

    func testRepeatedViewLoadingDoesNotDuplicateFilterOrContinueTargets() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        fixture.view.loadViewIfNeeded(); fixture.view.loadViewIfNeeded()
        fixture.view.filterButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.setups, 1)
        XCTAssertEqual(fixture.presenter.filters, 1)
        XCTAssertEqual(fixture.presenter.proceeds, 1)
    }
}
