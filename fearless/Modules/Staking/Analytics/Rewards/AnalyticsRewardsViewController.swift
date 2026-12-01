import UIKit
import SoraFoundation
import SoraUI

// swiftlint:disable colon
final class AnalyticsRewardsViewController:
    AnalyticsRewardsBaseViewController<
        AnalyticsRewardsViewModel,
        AnalyticsRewardsHeaderView,
        AnalyticsRewardsPresenter
    > {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Initial setup can request loading before UIKit attaches the refresh control.
        if case .loading = viewState,
           let refreshControl = rootView.tableView.refreshControl,
           !refreshControl.isRefreshing {
            refreshControl.programaticallyBeginRefreshing(in: rootView.tableView)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        rootView.headerView.pendingRewardsView.addTarget(
            self,
            action: #selector(handlePengingRewards),
            for: .touchUpInside
        )
        rootView.headerView.chartView.chartDelegate = self
    }

    @objc
    private func handlePengingRewards() {
        presenter.handlePendingRewardsAction()
    }
}

extension AnalyticsRewardsViewController: AnalyticsRewardsViewProtocol {
    var localizedTitle: LocalizableResource<String> {
        LocalizableResource { locale in
            R.string.localizable.stakingRewardsTitle(preferredLanguages: locale.rLanguages)
        }
    }

    func reload(viewState: AnalyticsViewState<AnalyticsRewardsViewModel>) {
        self.viewState = viewState
        // Scrolling follows the chart selection alone (didSelectXValue / didUnselect): selecting a value reloads the
        // view at once, and that reload must keep the table still while the selection is dragged along the chart.

        switch viewState {
        case .loading:
            if let refreshControl = rootView.tableView.refreshControl, !refreshControl.isRefreshing {
                refreshControl.programaticallyBeginRefreshing(in: rootView.tableView)
            }
        case let .loaded(viewModel):
            let hasSelection = viewModel.chartData.amounts.contains(where: \.selected)
            rootView.tableView.nsuiIsScrollEnabled = !hasSelection
            animateChartOnReload = !hasSelection
            rootView.tableView.refreshControl?.endRefreshing()
            rootView.headerView.bind(
                summaryViewModel: viewModel.summaryViewModel,
                chartData: viewModel.chartData,
                animateChart: animateChartOnReload,
                selectedPeriod: viewModel.selectedPeriod
            )
            rootView.tableView.reloadData()
            rootView.headerView.pendingRewardsView.isHidden = !viewModel.hasPendingRewards
        case .error:
            rootView.tableView.refreshControl?.endRefreshing()
        }
        reloadEmptyState(animated: true)
    }
}

extension AnalyticsRewardsViewController: FWChartViewDelegate {
    func didSelectXValue(_ value: Double) {
        rootView.tableView.nsuiIsScrollEnabled = false
        animateChartOnReload = false
        presenter.didSelectXValue(Int(value))
    }

    func didUnselect() {
        rootView.tableView.nsuiIsScrollEnabled = true
        animateChartOnReload = true
        presenter.didUnselectXValue()
    }
}
