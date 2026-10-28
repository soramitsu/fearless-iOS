import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class ContactAndSearchScreenCoverageTests: XCTestCase {
    func testStaleTableCallbacksAfterEmptyUpdateHaveNoRowsOrActions() {
        let output = ContactsOutputSpy()
        let view = controller(output: output)
        view.didReceive(sections: [section("Saved", addresses: ["Alice"])])
        view.didReceive(sections: [])
        XCTAssertEqual(view.tableView(view.rootView.tableView, numberOfRowsInSection: 0), 0)
        XCTAssertNil(view.tableView(view.rootView.tableView, titleForHeaderInSection: 0))
        view.tableView(
            view.rootView.tableView,
            willDisplay: ContactTableCell(style: .default, reuseIdentifier: nil),
            forRowAt: IndexPath(row: 0, section: 0)
        )
        view.tableView(view.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(output.addresses.isEmpty)
    }

    func testContactsLoadConfiguresTableAndRoutesNavigation() {
        let output = ContactsOutputSpy()
        let view = controller(output: output)
        view.loadViewIfNeeded()
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        view.rootView.createButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.actions, ["load", "back", "create"])
        XCTAssertTrue(view.rootView.tableView.delegate === view)
        XCTAssertTrue(view.rootView.tableView.dataSource === view)
    }

    func testContactSectionsExposeMatchingHeaderAndRowCounts() {
        let view = controller()
        view.didReceive(sections: [
            section("Saved", addresses: ["Alice", "Bob"]),
            section("Recent", addresses: ["Carol"])
        ])
        XCTAssertEqual(view.numberOfSections(in: view.rootView.tableView), 2)
        XCTAssertEqual(view.tableView(view.rootView.tableView, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(view.tableView(view.rootView.tableView, numberOfRowsInSection: 1), 1)
        XCTAssertEqual(view.tableView(view.rootView.tableView, titleForHeaderInSection: 1), "Recent")
        XCTAssertEqual(
            view.tableView(view.rootView.tableView, heightForRowAt: IndexPath(row: 0, section: 0)),
            52
        )
    }

    func testEmptyContactUpdateClearsPreviousTableSections() {
        let view = controller()
        view.didReceive(sections: [section("Saved", addresses: ["Alice"])])
        view.didReceive(sections: [])
        XCTAssertEqual(view.numberOfSections(in: view.rootView.tableView), 0)
        XCTAssertTrue(view.rootView.tableView.isHidden)
        XCTAssertFalse(view.rootView.emptyView.isHidden)
    }

    func testStaleContactSelectionAfterEmptyUpdateCannotSelectPreviousAddress() {
        let output = ContactsOutputSpy()
        let view = controller(output: output)
        view.didReceive(sections: [section("Saved", addresses: ["Alice"])])
        view.didReceive(sections: [])
        view.tableView(view.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(output.addresses.isEmpty)
    }

    func testSelectingAContactUsesItsSectionAndRow() {
        let output = ContactsOutputSpy()
        let view = controller(output: output)
        view.didReceive(sections: [
            section("Saved", addresses: ["Alice"]),
            section("Recent", addresses: ["Bob", "Carol"])
        ])
        view.tableView(view.rootView.tableView, didSelectRowAt: IndexPath(row: 1, section: 1))
        XCTAssertEqual(output.addresses, ["Carol"])
    }

    func testContactsRecoverFromEmptyStateWithOnlyNewRows() {
        let view = controller()
        view.didReceive(sections: [])
        view.didReceive(sections: [section("New", addresses: ["Bob"])])
        XCTAssertFalse(view.rootView.tableView.isHidden)
        XCTAssertTrue(view.rootView.emptyView.isHidden)
        XCTAssertEqual(view.numberOfSections(in: view.rootView.tableView), 1)
        XCTAssertEqual(view.tableView(view.rootView.tableView, titleForHeaderInSection: 0), "New")
        let cell = view.tableView(view.rootView.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(cell is ContactTableCell)
        view.tableView(view.rootView.tableView, willDisplay: cell, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(labels(cell).contains("Bob"))
    }

    func testEmptyContactsRefreshTextOnLocaleChange() {
        let view = ContactsViewLayout()
        view.locale = Locale(identifier: "en")
        view.showEmptyView()
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.emptyView.title, R.string.localizable.nftStubTitle(preferredLanguages: ["ja"]))
        XCTAssertEqual(
            view.emptyView.text,
            R.string.localizable.historyEmptyDescription(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(
            view.createButton.imageWithTitleView?.title,
            R.string.localizable.contactsCreateContact(preferredLanguages: ["ja"])
        )
    }

    func testContactsControllerForwardsLocaleAndReleasesWithoutButtonCycles() {
        var view: ContactsViewController? = controller()
        view?.didReceive(locale: Locale(identifier: "ja"))
        XCTAssertEqual(view?.rootView.locale.identifier, "ja")
        weak var released = view
        view = nil
        XCTAssertNil(released)
    }

    func testSearchModelRebindingClearsUnavailableSearchAndEmptyText() {
        let view = SelectableListViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(viewModel: .searchNetworkPlaceholder)
        XCTAssertFalse(view.searchTextField.isHidden)
        XCTAssertEqual(
            view.searchTextField.textField.placeholder,
            TextSearchViewModel.searchNetworkPlaceholder.placeholder.value(for: view.locale)
        )
        view.bind(viewModel: nil)
        XCTAssertTrue(view.searchTextField.isHidden)
        XCTAssertNil(view.searchTextField.textField.placeholder)
        XCTAssertEqual(view.emptyView.title, "")
        XCTAssertEqual(view.emptyView.text, "")
    }

    func testSearchLocaleChangeReevaluatesCurrentPlaceholderAndEmptyText() {
        let view = SelectableListViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(viewModel: .searchAssetPlaceholder)
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(
            view.searchTextField.textField.placeholder,
            TextSearchViewModel.searchAssetPlaceholder.placeholder.value(for: view.locale)
        )
        XCTAssertEqual(
            view.emptyView.text,
            TextSearchViewModel.searchAssetPlaceholder.emptyViewDescription
                .value(for: view.locale)
        )
    }

    func testEmptySearchStateRemainsVisibleAndHasUsableHeight() {
        let view = SelectableListViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 640))
        view.bind(viewModel: .searchNetworkPlaceholder)
        view.setEmptyView(vasible: true)
        view.layoutIfNeeded()
        XCTAssertTrue(view.tableView.isHidden)
        XCTAssertFalse(view.emptyView.isHidden)
        XCTAssertGreaterThan(view.emptyView.bounds.height, 100)
        view.setEmptyView(vasible: false)
        view.layoutIfNeeded()
        XCTAssertFalse(view.tableView.isHidden)
        XCTAssertTrue(view.emptyView.isHidden)
        XCTAssertGreaterThan(view.tableView.bounds.height, 100)
    }

    func testEmbeddedSearchSwitchesIndicatorAndCornerRadiusReversibly() {
        let view = SelectableListViewLayout()
        for embedded in [true, false, true] {
            view.bind(isEmbed: embedded)
            XCTAssertEqual(view.indicator.isHidden, embedded)
            XCTAssertEqual(view.layer.cornerRadius, embedded ? 0 : 20)
        }
        XCTAssertNotNil(view.keyboardAdoptableConstraint)
    }
}

private extension ContactAndSearchScreenCoverageTests {
    func controller(output: ContactsOutputSpy = ContactsOutputSpy()) -> ContactsViewController {
        let view = ContactsViewController(output: output, localizationManager: nil)
        view.loadViewIfNeeded()
        return view
    }

    func section(_ name: String, addresses: [String]) -> ContactsTableSectionModel {
        ContactsTableSectionModel(name: name, cellViewModels: addresses.map {
            ContactTableCellModel(contactType: .unsaved($0), delegate: nil, accountScoreViewModel: nil)
        })
    }

    func labels(_ view: UIView) -> [String] {
        view.subviews.flatMap { (($0 as? UILabel)?.text).map { [$0] } ?? labels($0) }
    }
}

private final class ContactsOutputSpy: ContactsViewOutput {
    var actions: [String] = []
    var addresses: [String] = []
    func didLoad(view _: ContactsViewInput) {
        actions.append("load")
    }

    func didTapBackButton() {
        actions.append("back")
    }

    func didTapCreateButton() {
        actions.append("create")
    }

    func didSelect(address: String) {
        addresses.append(address)
    }
}
