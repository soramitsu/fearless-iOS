import IrohaCrypto
import SSFModels
import SSFUtils
import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ModalPickerExtendedContractTests: XCTestCase {
    private typealias TextPicker = ModalPickerViewController<TitleWithSubtitleTableViewCell, TitleWithSubtitleViewModel>
    private typealias AccountPicker = ModalPickerViewController<AccountPickerTableViewCell, AccountPickerViewModel>
    private typealias PurchasePicker = ModalPickerViewController<PurchaseProviderPickerTableViewCell, IconWithTitleViewModel>
    private typealias IconPicker = ModalPickerViewController<IconWithTitleTableViewCell, IconWithTitleViewModel>
    private let locale = Locale(identifier: "en")

    func testAccountPickerPreservesNamesOrderAndExactSelection() throws {
        let accounts = [account("Alice", byte: 1), account("Bob", byte: 2)]
        let context = NSObject()
        let delegate = ModalPickerExtendedDelegate()
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerList(
            accounts, selectedAccount: accounts[1], title: LocalizableResource { _ in "Choose account" },
            delegate: delegate, context: context
        ) as? AccountPicker)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(picker.viewModels.map { $0.value(for: locale).title }, ["Alice", "Bob"])
        XCTAssertEqual(picker.localizedTitle?.value(for: locale), "Choose account")
        XCTAssertTrue(picker.delegate === delegate)
        XCTAssertTrue(picker.context === context)
        XCTAssertEqual(picker.preferredContentSize.height, picker.headerHeight + 2 * picker.cellHeight + picker.footerHeight)
        XCTAssertFalse(picker.viewModels[0].value(for: locale).icon is EmptyAccountIcon)
    }

    func testUnlistedAccountDoesNotSelectAnUnrelatedAccount() throws {
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerList(
            [account("Alice", byte: 1)], selectedAccount: account("Other", byte: 2),
            title: LocalizableResource { _ in "Account" }, delegate: nil, context: nil
        ) as? AccountPicker)
        XCTAssertEqual(picker.selectedIndex, NSNotFound)
        XCTAssertEqual(picker.viewModels.count, 1)
    }

    func testAccountPickerWithoutSelectionDoesNotAssumeFirstAccount() throws {
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerList(
            [account("Alice", byte: 1)], selectedAccount: nil,
            title: LocalizableResource { _ in "Account" }, delegate: nil, context: nil
        ) as? AccountPicker)
        XCTAssertEqual(picker.selectedIndex, NSNotFound)
    }

    func testInvalidDisplayAddressKeepsItsRowWithEmptyIcon() throws {
        let invalidAddress = "not:an:account"
        let invalid = fearless.ChainAccountResponse(chainId: "picker-test-chain", accountId: Data(repeating: 1, count: 32),
            publicKey: Data(repeating: 1, count: 32), name: "Unavailable address", cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: true, walletId: "public-fixture",
            legacyTonAddress: invalidAddress)
        XCTAssertEqual(invalid.toAddress(), invalidAddress)
        XCTAssertThrowsError(try UniversalIconGenerator().generateFromAddress(invalidAddress))
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerList(
            [invalid], selectedAccount: invalid, title: LocalizableResource { _ in "Account" },
            delegate: nil, context: nil
        ) as? AccountPicker)
        XCTAssertEqual(picker.viewModels.count, 1)
        XCTAssertEqual(picker.viewModels[0].value(for: locale).title, "Unavailable address")
        XCTAssertTrue(picker.viewModels[0].value(for: locale).icon is EmptyAccountIcon)
        XCTAssertEqual(picker.selectedIndex, 0)
    }

    func testEmptyAccountPickerHasNoRowsOrSelectedAccount() throws {
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerList(
            [], selectedAccount: nil, title: LocalizableResource { _ in "Account" },
            delegate: nil, context: nil
        ) as? AccountPicker)
        XCTAssertTrue(picker.viewModels.isEmpty)
        XCTAssertEqual(picker.selectedIndex, NSNotFound)
        XCTAssertEqual(picker.preferredContentSize.height, picker.headerHeight + picker.footerHeight)
    }

    func testPurchaseProviderRowsKeepTitlesIconsAndContextWithoutOpeningURLs() throws {
        let firstIcon = UIImage()
        let secondIcon = UIImage()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/purchase"))
        let delegate = ModalPickerExtendedDelegate()
        let context = NSObject()
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            [PurchaseAction(title: "First provider", url: url, icon: firstIcon),
             PurchaseAction(title: "Second provider", url: url, icon: secondIcon)],
            delegate: delegate, context: context
        ) as? PurchasePicker)
        let rows = picker.viewModels.map { $0.value(for: locale) }
        XCTAssertEqual(rows.map(\.title), ["First provider", "Second provider"])
        XCTAssertTrue(rows[0].icon === firstIcon)
        XCTAssertTrue(rows[1].icon === secondIcon)
        XCTAssertTrue(picker.delegate === delegate)
        XCTAssertTrue(picker.context === context)
        XCTAssertEqual(picker.selectedIndex, NSNotFound)
        XCTAssertEqual(picker.modalPresentationStyle, .custom)
        XCTAssertEqual(picker.preferredContentSize.height, picker.headerHeight + 2 * picker.cellHeight + picker.footerHeight)
    }

    func testEmptyPurchaseProviderListDoesNotPresentAnEmptyActionMenu() {
        XCTAssertNil(ModalPickerFactory.createPickerForList([PurchaseAction](), delegate: nil, context: nil))
    }

    func testStakeBreakdownKeepsLocalizedAmountsPricesAndOrder() throws {
        let rows = [LocalizableResource<StakingAmountViewModel> { locale in
            StakingAmountViewModel(title: locale.identifier == "ja" ? "自己" : "Own",
                balance: BalanceViewModel(amount: "12 DOT", price: "$24"))
        }, LocalizableResource<StakingAmountViewModel> { _ in
            StakingAmountViewModel(title: "Nominators", balance: BalanceViewModel(amount: "30 DOT", price: nil))
        }]
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForList(rows, delegate: nil, context: nil)
            as? ModalPickerViewController<BottomSheetInfoBalanceCell, StakingAmountViewModel>)
        XCTAssertEqual(picker.viewModels.map { $0.value(for: locale).title }, ["Own", "Nominators"])
        XCTAssertEqual(picker.viewModels[0].value(for: Locale(identifier: "ja")).title, "自己")
        XCTAssertEqual(picker.viewModels[0].value(for: locale).balance.amount, "12 DOT")
        XCTAssertEqual(picker.viewModels[0].value(for: locale).balance.price, "$24")
        XCTAssertNil(picker.viewModels[1].value(for: locale).balance.price)
        XCTAssertEqual(picker.selectedIndex, NSNotFound)
        XCTAssertEqual(picker.separatorStyle, .singleLine)
        XCTAssertEqual(picker.preferredContentSize.height, picker.headerHeight + 2 * picker.cellHeight + picker.footerHeight)
    }

    func testEmptyStakeBreakdownDoesNotPresentAnEmptySheet() {
        XCTAssertNil(ModalPickerFactory.createPickerForList(
            [LocalizableResource<StakingAmountViewModel>](), delegate: nil, context: nil))
    }

    func testJsonExportChoicesPreserveRequestedOrderAndCallbackIndex() throws {
        var selected: [Int] = []
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            [JsonExportAction.text, .file], callback: { selected.append($0) }, context: nil
        ) as? TextPicker)
        XCTAssertEqual(picker.viewModels.map { $0.value(for: locale).title },
                       [JsonExportAction.text.localizableTitle(for: locale), JsonExportAction.file.localizableTitle(for: locale)])
        XCTAssertTrue(picker.viewModels.allSatisfy { $0.value(for: locale).subtitle.isEmpty })
        XCTAssertFalse(picker.showSelection)
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(selected, [1])
    }

    func testEmptyJsonExportAndChainActionMenusAreUnavailable() {
        XCTAssertNil(ModalPickerFactory.createPickerForList([JsonExportAction](), callback: nil, context: nil))
        XCTAssertNil(ModalPickerFactory.createPickerForList(title: "Actions", [ChainAction](), callback: nil, context: nil))
    }

    func testCurrencySelectionMatchesIdentifierInsteadOfDisplayMetadata() throws {
        let rows = [currency("usd", icon: "https://example.invalid/usd.png"), currency("eur", icon: "http://[")]
        let selected = Currency(id: "eur", symbol: "different", name: "Other metadata", icon: "", isSelected: false)
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForSelectCurrency(
            supportedСurrencies: rows, selectedCurrency: selected, callback: nil
        ) as? IconPicker)
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertEqual(picker.viewModels.map { $0.value(for: locale).title }, ["USD", "EUR"])
        XCTAssertNotNil(picker.viewModels[0].value(for: locale).remoteImageViewModel)
        XCTAssertNil(picker.viewModels[1].value(for: locale).remoteImageViewModel)
        XCTAssertTrue(picker.showSelection)
        XCTAssertFalse(picker.presenterCanDrag)
        XCTAssertEqual(picker.preferredContentSize.height, UIScreen.main.bounds.height / 3)
    }

    func testUnlistedCurrencyFallsBackToFirstAvailableRow() throws {
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForSelectCurrency(
            supportedСurrencies: [currency("usd")], selectedCurrency: currency("jpy"), callback: nil
        ) as? IconPicker)
        XCTAssertEqual(picker.selectedIndex, 0)
        XCTAssertEqual(picker.viewModels.first?.value(for: locale).title, "USD")
    }

    func testFilterPickerKeepsModelIdentityAndRemainsOpenForChanges() throws {
        let first = TitleSwitchTableViewCellModel(icon: nil, title: "Hide zero balances", switchIsOn: true)
        let second = TitleSwitchTableViewCellModel(icon: UIImage(), title: "Show inactive", switchIsOn: false)
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForFilterOptions(options: [first, second])
            as? ModalPickerViewController<TitleSwitchTableViewCell, TitleSwitchTableViewCellModel>)
        XCTAssertTrue(picker.viewModels[0].value(for: locale) === first)
        XCTAssertTrue(picker.viewModels[1].value(for: locale) === second)
        XCTAssertFalse(picker.showSelection)
        XCTAssertFalse(picker.hideWhenDidSelected)
        try withAttached(picker) { table in
            let firstCell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)))
            let secondCell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 1, section: 0)))
            XCTAssertTrue(try XCTUnwrap(descendants(firstCell).compactMap { $0 as? UISwitch }.first).isOn)
            XCTAssertFalse(try XCTUnwrap(descendants(secondCell).compactMap { $0 as? UISwitch }.first).isOn)
        }
    }

    func testSortPickerPreservesOptionIdentitySelectionAndDismissal() throws {
        let first = SortPickerTableViewCellModel(title: "Members", switchIsOn: false, sortOption: .numberOfMembers)
        let second = SortPickerTableViewCellModel(title: "Total stake", switchIsOn: true, sortOption: .totalStake(assetSymbol: "DOT"))
        var selected: [Int] = []
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForSortOptions(
            options: [first, second], callback: { selected.append($0) }
        ) as? ModalPickerViewController<SortPickerTableViewCell, SortPickerTableViewCellModel>)
        XCTAssertTrue(picker.viewModels[0].value(for: locale) === first)
        XCTAssertTrue(picker.viewModels[1].value(for: locale) === second)
        XCTAssertFalse(picker.showSelection)
        XCTAssertTrue(picker.hideWhenDidSelected)
        let presenter = ModalPickerExtendedPresenter()
        picker.presenter = presenter
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(selected, [1])
        XCTAssertEqual(presenter.hidden.count, 1)
        XCTAssertTrue(presenter.hidden.first === picker)
    }

    func testNonselectableActionRowsStayUncheckmarkedAfterVisibleRowTap() throws {
        let picker = try textPicker()
        picker.hideWhenDidSelected = false
        var selected: [Int] = []
        picker.selectionCallback = { selected.append($0) }
        try withAttached(picker) { table in
            let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 1, section: 0)) as? TitleWithSubtitleTableViewCell)
            XCTAssertFalse(picker.showSelection)
            XCTAssertFalse(cell.checkmarked)
            picker.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
            XCTAssertFalse(cell.checkmarked, "An action menu must not display a selection checkmark after tapping a visible row.")
            XCTAssertEqual(picker.selectedIndex, 1)
            XCTAssertEqual(selected, [1])
        }
    }

    func testSelectableRowsMoveTheVisibleCheckmarkToTheNewSelection() throws {
        let picker = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            [CryptoType.sr25519, .ed25519], selectedType: .sr25519, delegate: nil, context: nil
        ) as? TextPicker)
        picker.hideWhenDidSelected = false
        try withAttached(picker) { table in
            let old = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)) as? TitleWithSubtitleTableViewCell)
            let next = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 1, section: 0)) as? TitleWithSubtitleTableViewCell)
            XCTAssertTrue(old.checkmarked)
            XCTAssertFalse(next.checkmarked)
            picker.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
            XCTAssertFalse(old.checkmarked)
            XCTAssertTrue(next.checkmarked)
            XCTAssertEqual(picker.selectedIndex, 1)
        }
    }

    func testStaleRowTapAfterOptionsAreRemovedDoesNotDismissOrDeliverAnInvalidIndex() throws {
        let picker = try textPicker()
        let presenter = ModalPickerExtendedPresenter()
        let delegate = ModalPickerExtendedDelegate()
        picker.presenter = presenter
        picker.delegate = delegate
        var selected: [Int] = []
        picker.selectionCallback = { selected.append($0) }
        let originalRows = picker.viewModels
        picker.viewModels = []
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(selected.isEmpty)
        XCTAssertTrue(delegate.selected.isEmpty)
        XCTAssertTrue(presenter.hidden.isEmpty)
        picker.viewModels = originalRows
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(selected, [1])
        XCTAssertEqual(delegate.selected, [1])
        XCTAssertEqual(presenter.hidden.count, 1)
    }

    func testOutOfRangeRowTapPreservesSelectionAndDoesNotNotifyDelegates() throws {
        let picker = try textPicker()
        picker.selectedIndex = 1
        let delegate = ModalPickerExtendedDelegate()
        picker.delegate = delegate
        var selected: [Int] = []
        picker.selectionCallback = { selected.append($0) }
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 7, section: 0))
        XCTAssertEqual(picker.selectedIndex, 1)
        XCTAssertTrue(delegate.selected.isEmpty)
        XCTAssertTrue(selected.isEmpty)
        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(picker.selectedIndex, 0)
        XCTAssertEqual(delegate.selected, [0])
        XCTAssertEqual(selected, [0])
    }

    func testAddActionDeliversContextAndDismissesExactlyOnce() throws {
        let picker = try textPicker()
        let delegate = ModalPickerExtendedDelegate()
        let presenter = ModalPickerExtendedPresenter()
        let context = NSObject()
        picker.delegate = delegate
        picker.presenter = presenter
        picker.context = context
        picker.actionType = .add
        picker.icon = UIImage()
        try withAttached(picker) { _ in
            let action = try control(in: picker, action: "handleAction")
            action.sendActions(for: .touchUpInside)
        }
        XCTAssertEqual(delegate.actionContexts.count, 1)
        XCTAssertTrue(try XCTUnwrap(delegate.actionContexts.first ?? nil) === context)
        XCTAssertTrue(delegate.selected.isEmpty)
        XCTAssertEqual(presenter.hidden.count, 1)
        XCTAssertEqual(presenter.animated, [true])
    }

    func testCloseButtonDismissesWithoutSelectingAnOption() throws {
        let picker = try textPicker()
        let delegate = ModalPickerExtendedDelegate()
        let presenter = ModalPickerExtendedPresenter()
        picker.delegate = delegate
        picker.presenter = presenter
        picker.hasCloseItem = true
        try withAttached(picker) { _ in
            try control(in: picker, action: "handleClose").sendActions(for: .touchUpInside)
        }
        XCTAssertEqual(presenter.hidden.count, 1)
        XCTAssertTrue(delegate.selected.isEmpty)
        XCTAssertTrue(delegate.actionContexts.isEmpty)
    }

    func testPresenterDismissalReportsCancellationWithTheOriginalContext() throws {
        let picker = try textPicker()
        let delegate = ModalPickerExtendedDelegate()
        let presenter = ModalPickerExtendedPresenter()
        let context = NSObject()
        picker.delegate = delegate
        picker.context = context
        picker.presenterDidHide(presenter)
        XCTAssertEqual(delegate.cancelContexts.count, 1)
        XCTAssertTrue(try XCTUnwrap(delegate.cancelContexts.first ?? nil) === context)
        XCTAssertTrue(delegate.selected.isEmpty)
        picker.presenterCanDrag = false
        XCTAssertFalse(picker.presenterCanDrag(presenter))
        picker.presenterCanDrag = true
        XCTAssertTrue(picker.presenterCanDrag(presenter))
    }

    private func account(_ name: String, byte: UInt8) -> fearless.ChainAccountResponse {
        fearless.ChainAccountResponse(chainId: "picker-test-chain", accountId: Data(repeating: byte, count: 32),
            publicKey: Data(repeating: byte, count: 32), name: name, cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: true, walletId: "public-fixture")
    }

    private func currency(_ id: String, icon: String = "") -> Currency {
        Currency(id: id, symbol: id, name: id, icon: icon, isSelected: false)
    }

    private func textPicker() throws -> TextPicker {
        try XCTUnwrap(ModalPickerFactory.createPicker(viewModels: [
            TitleWithSubtitleViewModel(title: "First", subtitle: "One"),
            TitleWithSubtitleViewModel(title: "Second", subtitle: "Two")
        ], callback: nil) as? TextPicker)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func control(in picker: UIViewController, action: String) throws -> UIControl {
        try XCTUnwrap(descendants(picker.view).compactMap { $0 as? UIControl }.first {
            $0.actions(forTarget: picker, forControlEvent: .touchUpInside)?.contains(action) == true
        })
    }

    private func withAttached(_ picker: UIViewController, body: (UITableView) throws -> Void) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = picker
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKey?.makeKey()
        }
        picker.loadViewIfNeeded()
        window.layoutIfNeeded()
        picker.view.layoutIfNeeded()
        let table = try XCTUnwrap(descendants(picker.view).compactMap { $0 as? UITableView }.first)
        table.reloadData()
        table.layoutIfNeeded()
        try body(table)
    }
}

private final class ModalPickerExtendedDelegate: ModalPickerViewControllerDelegate {
    var selected: [Int] = []
    var actionContexts: [AnyObject?] = []
    var cancelContexts: [AnyObject?] = []
    func modalPickerDidSelectModelAtIndex(_ index: Int, context _: AnyObject?) { selected.append(index) }
    func modalPickerDidSelectAction(context: AnyObject?) { actionContexts.append(context) }
    func modalPickerDidCancel(context: AnyObject?) { cancelContexts.append(context) }
}

private final class ModalPickerExtendedPresenter: ModalPresenterProtocol {
    var hidden: [ModalViewProtocol] = []
    var animated: [Bool] = []
    func hide(view: ModalViewProtocol, animated: Bool) {
        hidden.append(view)
        self.animated.append(animated)
    }
}
