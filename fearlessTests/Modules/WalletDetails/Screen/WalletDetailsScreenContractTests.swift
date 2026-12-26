import UIKit
import XCTest
@testable import fearless

final class WalletDetailsScreenContractTests: XCTestCase {
    func testLoadingConnectsOutputOnceWithoutSendingUserActions() {
        let f = WalletDetailsScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.output.view === f.screen)
        XCTAssertEqual(f.output.closes, 0)
        XCTAssertEqual(f.output.exports, 0)
        XCTAssertTrue(f.output.searches.isEmpty)
        XCTAssertTrue(f.output.actions.isEmpty)
    }

    func testUnboundScreenHasNoRowsOrEmptyResultOverlay() {
        let f = WalletDetailsScreenFixture()
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 0)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 0)
        XCTAssertNil(f.screen.tableView(f.table, viewForHeaderInSection: 0))
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.layout.exportButton.isHidden)
    }

    func testNormalSectionsKeepIndependentCountsAndHeaderTitles() throws {
        let f = WalletDetailsScreenFixture()
        f.bind()
        XCTAssertEqual(f.table.numberOfSections, 2)
        XCTAssertEqual(f.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(f.table.numberOfRows(inSection: 1), 2)
        let first = try XCTUnwrap(f.screen.tableView(f.table, viewForHeaderInSection: 0))
        let second = try XCTUnwrap(f.screen.tableView(f.table, viewForHeaderInSection: 1))
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("PRIMARY NETWORKS", in: first))
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("ADDITIONAL NETWORKS", in: second))
    }

    func testExportSectionsKeepIndependentCountsAndHeaderTitles() throws {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        XCTAssertEqual(f.table.numberOfSections, 2)
        XCTAssertEqual(f.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(f.table.numberOfRows(inSection: 1), 2)
        let second = try XCTUnwrap(f.screen.tableView(f.table, viewForHeaderInSection: 1))
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("ADDITIONAL NETWORKS", in: second))
    }

    func testNormalBindingDisplaysWalletAndLeavesNoExportInset() {
        let f = WalletDetailsScreenFixture()
        f.bind()
        XCTAssertEqual(f.layout.navigationLabel.text, "Wallet details")
        XCTAssertEqual(f.layout.walletView.title, "Synthetic wallet")
        XCTAssertFalse(f.layout.walletView.isHidden)
        XCTAssertTrue(f.layout.exportButton.isHidden)
        XCTAssertEqual(f.table.contentInset.bottom, 0)
    }

    func testExportBindingDisplaysWalletAndReservesActionSpace() {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        XCTAssertEqual(f.layout.navigationLabel.text, "Export accounts")
        XCTAssertEqual(f.layout.walletView.title, "Synthetic wallet")
        XCTAssertFalse(f.layout.exportButton.isHidden)
        XCTAssertEqual(f.table.contentInset.bottom, UIConstants.actionHeight + 2 * UIConstants.bigOffset)
    }

    func testReturningFromExportToNormalHidesExportAction() {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        XCTAssertFalse(f.layout.exportButton.isHidden)
        f.bind(name: "Replacement wallet")
        XCTAssertTrue(f.layout.exportButton.isHidden)
        XCTAssertEqual(f.layout.walletView.title, "Replacement wallet")
        XCTAssertEqual(f.table.contentInset.bottom, 0)
    }

    func testModeChangesPreserveUnrelatedContentInsets() {
        let f = WalletDetailsScreenFixture()
        f.table.contentInset = UIEdgeInsets(top: 3, left: 7, bottom: 11, right: 13)
        for exporting in [true, false] {
            f.bind(exporting: exporting)
            XCTAssertEqual(f.table.contentInset.top, 3)
            XCTAssertEqual(f.table.contentInset.left, 7)
            XCTAssertEqual(f.table.contentInset.right, 13)
        }
    }

    func testVisibleNormalCellsBindCurrentNetworkAndAddress() throws {
        let f = WalletDetailsScreenFixture()
        f.bind()
        f.show()
        let cell = try f.cell(row: 1, section: 1)
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("Network third", in: cell))
        let address = try WalletDetailsScreenFixture.label("address-third", in: cell)
        XCTAssertFalse(address.isHidden)
        XCTAssertEqual(f.screen.tableView(f.table, heightForRowAt: IndexPath(row: 1, section: 1)), cell.bounds.height, accuracy: 0.5)
        XCTAssertTrue(cell.delegate === f.screen)
    }

    func testVisibleExportCellBindsItsOwnNetworkAndDelegate() throws {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        f.show()
        let cell = try f.cell(section: 1)
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("Network second", in: cell))
        XCTAssertNotNil(try WalletDetailsScreenFixture.label("address-second", in: cell))
        XCTAssertTrue(cell.delegate === f.screen)
    }

    func testNormalRowActionUsesSectionAndRowIdentity() throws {
        let f = WalletDetailsScreenFixture()
        f.bind()
        f.show()
        try f.screen.didTapActions(f.cell(row: 1, section: 1))
        XCTAssertEqual(f.output.actions.map { $0.chain.chainId }, ["synthetic-screen-third"])
        let account = try XCTUnwrap(f.output.actions.first?.account)
        XCTAssertEqual(account.chainId, "synthetic-screen-third")
        XCTAssertEqual(account.walletId, "synthetic-wallet-third")
        XCTAssertEqual(account.accountId, Data(repeating: 0x51, count: 32))
    }

    func testMissingAccountRowForwardsNilWithoutBorrowingAnotherAccount() throws {
        let f = WalletDetailsScreenFixture()
        f.bind(sections: [WalletDetailsSection(title: "Accounts", viewModels: [f.row(), f.row(id: "missing", missing: true)])])
        f.show()
        try f.screen.didTapActions(f.cell(row: 1))
        XCTAssertEqual(f.output.actions.map { $0.chain.chainId }, ["synthetic-screen-missing"])
        XCTAssertNil(try XCTUnwrap(f.output.actions.first).account)
    }

    func testExportRowActionsDoNotOpenNormalAccountMenu() throws {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        f.show()
        try f.screen.didTapActions(f.cell())
        XCTAssertTrue(f.output.actions.isEmpty)
    }

    func testDetachedCellCannotOpenAnUnrelatedAccountMenu() {
        let f = WalletDetailsScreenFixture()
        f.bind()
        f.screen.didTapActions(WalletDetailsTableCell(style: .default, reuseIdentifier: nil))
        XCTAssertTrue(f.output.actions.isEmpty)
    }

    func testRebindingRoutesVisibleActionToReplacementModel() throws {
        let f = WalletDetailsScreenFixture()
        f.bind()
        f.show()
        f.bind(sections: [WalletDetailsSection(title: "Replacement", viewModels: [f.row(id: "replacement")])])
        XCTAssertEqual(f.table.numberOfSections, 1)
        XCTAssertEqual(f.table.numberOfRows(inSection: 0), 1)
        try f.screen.didTapActions(f.cell())
        XCTAssertEqual(f.output.actions.map { $0.chain.chainId }, ["synthetic-screen-replacement"])
    }

    func testNativeCloseButtonForwardsOneCloseIntent() {
        let f = WalletDetailsScreenFixture()
        f.layout.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.closes, 1)
        XCTAssertEqual(f.output.exports, 0)
    }

    func testNativeExportButtonForwardsOneExportIntent() {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        f.layout.exportButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.exports, 1)
        XCTAssertEqual(f.output.closes, 0)
    }

    func testSearchChangeAndReturnForwardCurrentTextWithoutExporting() {
        let f = WalletDetailsScreenFixture()
        let search = f.layout.searchTextField
        search.textField.text = "Polkadot"
        search.textFieldDidChange()
        search.textField.text = "Kusama"
        XCTAssertTrue(search.textFieldShouldReturn(search.textField))
        search.onTextDidChanged?(nil)
        XCTAssertEqual(f.output.searches, ["Polkadot", "Kusama", nil])
        XCTAssertEqual(f.output.exports, 0)
    }

    func testRetainedSearchCallbackDoesNotRetainClosedScreen() {
        let output = WalletDetailsScreenOutput()
        var screen: WalletDetailsViewController? = WalletDetailsViewController(output: output)
        weak var weakScreen = screen
        screen?.loadViewIfNeeded()
        let search = screen?.rootView.searchTextField
        screen = nil
        XCTAssertNil(weakScreen)
        search?.onTextDidChanged?("late")
        XCTAssertTrue(output.searches.isEmpty)
    }

    func testEmptyNormalResultsShowLocalizedEmptyState() throws {
        let f = WalletDetailsScreenFixture()
        f.bind(sections: [])
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.screen.contentViewForEmptyState === f.layout.container)
        let empty = try XCTUnwrap(f.screen.viewForEmptyState as? EmptyView)
        XCTAssertEqual(empty.title, R.string.localizable.emptyViewTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(empty.text, R.string.localizable.emptyViewDescription(preferredLanguages: ["en"]))
        XCTAssertEqual(empty.iconMode.iconSize, 56)
        XCTAssertNotNil(empty.image)
    }

    func testEmptyExportResultsShowEmptyStateUntilAccountsArrive() {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true, sections: [])
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        f.bind(exporting: true)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertEqual(f.table.numberOfSections, 2)
    }

    func testLoadedNormalAccountsClearPreviousEmptyState() {
        let f = WalletDetailsScreenFixture()
        f.bind(sections: [])
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        f.bind()
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(WalletDetailsScreenFixture.descendants(f.layout.container, of: EmptyView.self).isEmpty)
    }

    func testLocalizationUpdatesSearchAndExportWithoutDuplicatingTargets() {
        let f = WalletDetailsScreenFixture()
        f.bind(exporting: true)
        for _ in 0 ..< 2 {
            f.screen.didReceive(locale: Locale(identifier: "en"))
        }
        XCTAssertEqual(f.layout.exportButton.imageWithTitleView?.title, R.string.localizable.accountExportAction(preferredLanguages: ["en"]))
        XCTAssertEqual(f.layout.searchTextField.textField.placeholder, R.string.localizable.selectNetworkSearchPlaceholder(preferredLanguages: ["en"]))
        XCTAssertEqual(f.table.numberOfSections, 2)
        f.layout.exportButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.exports, 1)
        XCTAssertEqual(f.output.loads, 1)
    }

    func testRepeatedAppearanceKeepsOneKeyboardHandlerUntilDisappearance() throws {
        let f = WalletDetailsScreenFixture()
        f.screen.viewWillAppear(false)
        let first = try XCTUnwrap(f.screen.keyboardHandler)
        f.screen.viewWillAppear(false)
        XCTAssertTrue(first === f.screen.keyboardHandler)
        XCTAssertNotNil(f.screen.target)
        XCTAssertEqual(f.screen.offsetFromKeyboardWithInset(50), 0)
        f.screen.viewDidDisappear(false)
        XCTAssertNil(f.screen.keyboardHandler)
        f.screen.viewWillAppear(false)
        XCTAssertFalse(first === f.screen.keyboardHandler)
    }

    func testMissingAccountHidesAddressAndShowsHint() throws {
        let f = WalletDetailsScreenFixture()
        let cell = WalletDetailsTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(to: f.row(missing: true))
        XCTAssertTrue(try WalletDetailsScreenFixture.label("address-first", in: cell).isHidden)
        let hint = try XCTUnwrap(WalletDetailsScreenFixture.descendants(cell, of: HintView.self).first {
            $0.titleLabel.text == R.string.localizable.noAccountFound(preferredLanguages: ["en"])
        })
        XCTAssertFalse(hint.isHidden)
        XCTAssertEqual(try WalletDetailsScreenFixture.label("Network first", in: cell).alpha, 0.5)
    }

    func testUnsupportedNetworkHidesAddressAndShowsUnsupportedHint() throws {
        let f = WalletDetailsScreenFixture()
        let model = f.row(supported: false)
        XCTAssertFalse(model.chain.isSupported)
        let cell = WalletDetailsTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(to: model)
        XCTAssertTrue(try WalletDetailsScreenFixture.label("address-first", in: cell).isHidden)
        let hint = try XCTUnwrap(WalletDetailsScreenFixture.descendants(cell, of: HintView.self).first {
            $0.titleLabel.text == R.string.localizable.commonUnsupported(preferredLanguages: ["en"])
        })
        XCTAssertFalse(hint.isHidden)
    }

    func testReusedCellRestoresSupportedAccountVisibilityAndOpacity() throws {
        let f = WalletDetailsScreenFixture()
        let cell = WalletDetailsTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(to: f.row(missing: true, supported: false))
        cell.prepareForReuse()
        cell.bind(to: f.row(id: "replacement"))
        let address = try WalletDetailsScreenFixture.label("address-replacement", in: cell)
        XCTAssertFalse(address.isHidden)
        XCTAssertEqual(address.alpha, 1)
        XCTAssertEqual(try WalletDetailsScreenFixture.label("Network replacement", in: cell).alpha, 1)
        XCTAssertTrue(WalletDetailsScreenFixture.descendants(cell, of: HintView.self).allSatisfy(\.isHidden))
    }

    func testActionAvailabilityControlsOnlyTheNativeMenuAffordance() throws {
        let f = WalletDetailsScreenFixture()
        let cell = WalletDetailsTableCell(style: .default, reuseIdentifier: nil)
        let action = try XCTUnwrap(WalletDetailsScreenFixture.descendants(cell, of: UIImageView.self).first {
            !($0.gestureRecognizers ?? []).isEmpty
        })
        for available in [true, false, true] {
            cell.bind(to: f.row(actions: available))
            XCTAssertEqual(action.isHidden, !available)
            XCTAssertFalse(try WalletDetailsScreenFixture.label("address-first", in: cell).isHidden)
        }
        cell.bind(to: f.row(supported: false))
        XCTAssertTrue(action.isHidden)
    }

    func testReusedHeaderReplacesPreviousTitle() {
        let header = WalletDetailsTableHeaderView(reuseIdentifier: nil)
        header.setTitle(text: "First network")
        header.setTitle(text: "Second network")
        let labels = WalletDetailsScreenFixture.descendants(header, of: UILabel.self)
        XCTAssertEqual(labels.map(\.text), ["SECOND NETWORK"])
    }
}
