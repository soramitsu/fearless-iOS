import SoraFoundation
import UIKit
import XCTest
@testable import fearless

struct HistoryScreenFixture {
    let presenter = HistoryScreenPresenter()
    let delegate = HistoryScreenDelegate()
    let locale: LocalizationManager
    let view: WalletTransactionHistoryViewController
    var table: UITableView {
        view.rootView.tableView
    }

    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        view = WalletTransactionHistoryViewController(presenter: presenter, localizationManager: locale)
        view.delegate = delegate
        view.loadViewIfNeeded()
    }

    func receive(ids: [String], mode: WalletTransactionHistoryViewFilterMode = .multiple) {
        let rows = ids.map { id in
            WalletTransactionHistoryCellViewModel(
                transaction: AssetTransactionData(
                    transactionId: id, status: .commited, assetId: "DOT", peerId: "peer", peerFirstName: nil,
                    peerLastName: nil, peerName: "Peer", details: "Transfer", amount: .init(value: 1),
                    fees: [], timestamp: 100, type: "TRANSFER", reason: nil, context: nil
                ),
                address: "peer",
                icon: nil,
                transactionType: "Transfer",
                amountString: "1 DOT",
                timeString: "12:00",
                statusIcon: nil,
                status: .commited,
                incoming: true,
                imageViewModel: nil
            )
        }
        let sections = rows.isEmpty ? [] : [WalletTransactionHistorySection(title: "Today", items: rows)]
        view.didReceive(state: .reloaded(viewModel: WalletTransactionHistoryViewModel(
            sections: sections, lastChanges: [], filtering: mode
        )))
    }
}

final class HistoryScreenPresenter: WalletTransactionHistoryPresenterProtocol {
    func retryHistory() {}
    func viewHistoryOnExplorer() {}

    var setups = 0
    var pages = 0
    var filters = 0
    var segments: [Int] = []
    var selectedIDs: [String] = []
    func setup(with _: WalletTransactionHistoryViewProtocol) {
        setups += 1
    }

    func loadNext() -> Bool {
        pages += 1; return false
    }

    func didSelect(viewModel: WalletTransactionHistoryCellViewModel) {
        selectedIDs.append(viewModel.transaction.transactionId)
    }

    func didTapFiltersButton() {
        filters += 1
    }

    func didChangeFiltersSliderValue(index: Int) {
        segments.append(index)
    }
}

final class HistoryScreenDelegate: DraggableDelegate {
    let item = UINavigationItem()
    var presentationNavigationItem: UINavigationItem? {
        item
    }

    var collapses = 0
    func wantsTransit(to draggableState: DraggableState, animating: Bool) {
        if draggableState == .compact, animating {
            collapses += 1
        }
    }
}
