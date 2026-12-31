import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
struct HistoryPaneFixture {
    let output: HistoryPaneOutput
    let locale: LocalizationManager
    let view: WalletTransactionHistoryViewController

    var table: UITableView { view.rootView.tableView }

    init() throws {
        output = HistoryPaneOutput()
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        view = WalletTransactionHistoryViewController(presenter: output, localizationManager: locale)
        view.loadViewIfNeeded()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.set(contentInsets: .zero, for: .compact)
        layout()
    }

    func reload(_ sections: [WalletTransactionHistorySection]) {
        receive(.reloaded(viewModel: WalletTransactionHistoryViewModel(
            sections: sections, lastChanges: [], filtering: .multiple
        )))
    }

    func update(
        _ sections: [WalletTransactionHistorySection],
        changes: [WalletTransactionHistoryChange]
    ) {
        receive(.loaded(viewModel: WalletTransactionHistoryViewModel(
            sections: sections, lastChanges: changes, filtering: .multiple
        )))
    }

    func layout() {
        view.view.setNeedsLayout()
        view.view.layoutIfNeeded()
        table.layoutIfNeeded()
    }

    func cell(row: Int, section: Int = 0) throws -> WalletTransactionHistoryCell {
        try XCTUnwrap(table.cellForRow(at: IndexPath(row: row, section: section)) as? WalletTransactionHistoryCell)
    }

    private func receive(_ state: WalletTransactionHistoryViewState) {
        UIView.performWithoutAnimation {
            view.didReceive(state: state)
            layout()
        }
    }
}

final class HistoryPaneOutput: WalletTransactionHistoryPresenterProtocol {
    func retryHistory() {}
    func viewHistoryOnExplorer() {}

    private(set) var setups = 0
    private(set) var selectedIds: [String] = []
    private(set) var pages = 0
    weak var receivedView: AnyObject?

    func setup(with view: WalletTransactionHistoryViewProtocol) {
        setups += 1
        receivedView = view
    }

    func loadNext() -> Bool {
        pages += 1
        return false
    }

    func didSelect(viewModel: WalletTransactionHistoryCellViewModel) {
        selectedIds.append(viewModel.transaction.transactionId)
    }

    func didTapFiltersButton() {}
    func didChangeFiltersSliderValue(index _: Int) {}
}
