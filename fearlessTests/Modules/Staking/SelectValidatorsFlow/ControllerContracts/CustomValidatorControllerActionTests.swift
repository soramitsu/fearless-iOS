import UIKit
import XCTest
@testable import fearless

final class CustomValidatorControllerActionTests: XCTestCase {
    func testSelectingSecondSectionRoutesItsAddressWithoutOpeningDetails() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [
            CustomValidatorControllerFixture.section([CustomValidatorControllerFixture.cell("first")]),
            CustomValidatorControllerFixture.section([CustomValidatorControllerFixture.cell("second")])
        ]))
        fixture.view.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 1))
        XCTAssertEqual(fixture.presenter.selections, ["second"])
        XCTAssertTrue(fixture.presenter.details.isEmpty)
    }

    func testRowSelectionDeselectsTheTableHighlightAfterRouting() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        let index = IndexPath(row: 0, section: 0)
        fixture.table.selectRow(at: index, animated: false, scrollPosition: .none)
        XCTAssertEqual(fixture.table.indexPathForSelectedRow, index)
        fixture.view.tableView(fixture.table, didSelectRowAt: index)
        XCTAssertNil(fixture.table.indexPathForSelectedRow)
        XCTAssertEqual(fixture.presenter.selections, ["account-1"])
    }

    func testVisibleInfoButtonRoutesDetailsForItsManagedCellOnly() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [CustomValidatorControllerFixture.section([
            CustomValidatorControllerFixture.cell("first"), CustomValidatorControllerFixture.cell("details-account")
        ])]))
        try fixture.visibleCell(row: 1).infoButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.details, ["details-account"])
        XCTAssertTrue(fixture.presenter.selections.isEmpty)
    }

    func testDetachedCellInfoCallbackCannotRouteAnUnownedAddress() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        let detached = CustomValidatorCell(style: .default, reuseIdentifier: nil)
        detached.bind(viewModel: CustomValidatorControllerFixture.cell("foreign-account"))
        detached.delegate = fixture.view
        detached.infoButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(fixture.presenter.details.isEmpty)
        XCTAssertTrue(fixture.presenter.selections.isEmpty)
    }

    func testFilterStateChangesImageAndButtonStillRoutesExactlyOnce() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.view.setFilterAppliedState(to: false)
        XCTAssertEqual(
            try CustomValidatorControllerFixture.imageData(fixture.view.filterButton.image(for: .normal)),
            try CustomValidatorControllerFixture.imageData(R.image.iconFilter())
        )
        fixture.view.setFilterAppliedState(to: true)
        XCTAssertEqual(
            try CustomValidatorControllerFixture.imageData(fixture.view.filterButton.image(for: .normal)),
            try CustomValidatorControllerFixture.imageData(R.image.iconFilterActive())
        )
        fixture.view.filterButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.filters, 1)
        XCTAssertEqual(fixture.presenter.proceeds, 0)
    }

    func testSelectedValidatorsAllowContinueAndRouteOneProceed() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        XCTAssertTrue(fixture.view.rootView.proceedButton.isEnabled)
        fixture.view.rootView.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.proceeds, 1)
        XCTAssertTrue(fixture.presenter.selections.isEmpty)
    }

    func testSearchFieldForwardsLatestTextAndExplicitClear() throws {
        let fixture = try CustomValidatorControllerFixture()
        let search = fixture.view.rootView.searchTextField
        search.textField.text = "5Alice"; search.textFieldDidChange()
        search.textField.text = "Bob"; search.textFieldDidChange()
        search.textField.text = ""; search.textFieldDidChange()
        XCTAssertEqual(fixture.presenter.searches, ["5Alice", "Bob", ""])
        XCTAssertEqual(fixture.presenter.filters, 0)
    }

    func testSearchReturnSubmitsTheCurrentQueryOnce() throws {
        let fixture = try CustomValidatorControllerFixture()
        let search = fixture.view.rootView.searchTextField
        search.textField.text = "Collator 42"
        XCTAssertTrue(search.textFieldShouldReturn(search.textField))
        XCTAssertEqual(fixture.presenter.searches, ["Collator 42"])
        XCTAssertFalse(search.textField.isFirstResponder)
    }
}
