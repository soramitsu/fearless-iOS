import UIKit
import SoraFoundation

final class StakingPayoutConfirmationViewController: UIViewController, ViewHolder, ImportantViewProtocol, HiddableBarWhenPushed {
    typealias RootViewType = StakingPayoutConfirmationViewLayout

    let presenter: StakingPayoutConfirmationPresenterProtocol

    private var singleViewModel: StakingPayoutConfirmationViewModel?
    private var feeViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var viewModel: [LocalizableResource<PayoutConfirmViewModel>] = []

    init(
        presenter: StakingPayoutConfirmationPresenterProtocol,
        localizationManager: LocalizationManagerProtocol?
    ) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = StakingPayoutConfirmationViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        rootView.networkFeeFooterView.actionButton
            .addTarget(self, action: #selector(confirmAction), for: .touchUpInside)

        rootView.navigationBar.backButton.addTarget(
            self,
            action: #selector(backButtonClicked),
            for: .touchUpInside
        )
        applyLocalization()
        setupTable()
        presenter.setup()
    }

    // MARK: - Private functions

    @objc private func confirmAction() {
        presenter.proceed()
    }

    @objc
    private func presentPayoutOptionsAction() {}

    @objc private func backButtonClicked() {
        presenter.didTapBackButton()
    }

    private func setupTable() {
        rootView.tableView.registerClassesForCell([
            AccountInfoTableViewCell.self,
            StakingPayoutRewardTableCell.self,
            StakingPayoutLabelTableCell.self
        ])

        rootView.tableView.dataSource = self
        rootView.tableView.delegate = self
        rootView.tableView.allowsSelection = false
    }

    private func lastAccountInfoIndex() -> Int? {
        let locale = localizationManager?.selectedLocale ?? Locale.current
        return viewModel.lastIndex { item in
            if case .accountInfo = item.value(for: locale) {
                return true
            } else {
                return false
            }
        }
    }
}

// MARK: - Localizible

extension StakingPayoutConfirmationViewController: Localizable {
    private func setupLocalization() {
        let locale = localizationManager?.selectedLocale ?? Locale.current

        rootView.locale = locale

        setupTitleLocalization(locale)
        setupConfirmViewLocalization(locale)
        rootView.bind(singleViewModel: singleViewModel)
    }

    private func setupTitleLocalization(_ locale: Locale) {
        title = R.string.localizable.commonConfirmTitle(preferredLanguages: locale.rLanguages)
    }

    private func setupConfirmViewLocalization(_ locale: Locale) {
        let localizedViewModel = feeViewModel?.value(for: locale)
        rootView.bind(feeViewModel: localizedViewModel)
    }

    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            rootView.tableView.reloadData()
            view.setNeedsLayout()
        }
    }
}

// MARK: - UITableViewDataSource

extension StakingPayoutConfirmationViewController: UITableViewDataSource {
    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        viewModel.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let locale = localizationManager?.selectedLocale ?? Locale.current

        switch viewModel[indexPath.row].value(for: locale) {
        case let .rewardAmountViewModel(viewModel):
            let cell = tableView.dequeueReusableCellWithType(
                StakingPayoutRewardTableCell.self
            )!
            cell.bind(
                model: viewModel
            )
            return cell

        case let .accountInfo(viewModel):
            let cell = tableView.dequeueReusableCellWithType(
                AccountInfoTableViewCell.self
            )!
            cell.delegate = self
            cell.bind(model: viewModel)
            return cell

        case let .restakeDestination(viewModel):
            let cell = tableView.dequeueReusableCellWithType(StakingPayoutLabelTableCell.self)!
            cell.bind(model: viewModel)
            return cell
        }
    }
}

extension StakingPayoutConfirmationViewController: UITableViewDelegate {
    func tableView(_: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        let locale = localizationManager?.selectedLocale ?? Locale.current
        switch viewModel[indexPath.row].value(for: locale) {
        case .accountInfo:
            return lastAccountInfoIndex() == indexPath.row ? 82 : 66.0
        default:
            return 48.0
        }
    }
}

// MARK: - StakingPayoutConfirmationViewProtocol

extension StakingPayoutConfirmationViewController: StakingPayoutConfirmationViewProtocol {
    func didReceive(feeViewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        self.feeViewModel = feeViewModel
        let locale = localizationManager?.selectedLocale ?? Locale.current
        setupConfirmViewLocalization(locale)
    }

    func didRecieve(viewModel: [LocalizableResource<PayoutConfirmViewModel>]) {
        self.viewModel = viewModel
        rootView.tableView.reloadData()

        rootView.bind(viewModel: viewModel)
    }

    func didReceive(singleViewModel: StakingPayoutConfirmationViewModel?) {
        self.singleViewModel = singleViewModel
        rootView.bind(singleViewModel: singleViewModel)
    }
}

extension StakingPayoutConfirmationViewController: AccountInfoTableViewCellDelegate {
    func accountInfoCellDidReceiveAction(_ cell: AccountInfoTableViewCell) {
        guard let indexPath = rootView.tableView.indexPath(for: cell) else {
            return
        }

        let locale = localizationManager?.selectedLocale ?? Locale.current

        guard case let .accountInfo(viewModel) = viewModel[indexPath.row]
            .value(for: locale) else {
            return
        }

        presenter.presentAccountOptions(for: viewModel)
    }
}

// MARK: - The seal (kit v4)

extension StakingPayoutConfirmationViewController: FWTransferSealShowing {
    /// The seal takes the app's full-page loader's place, and leaves with it.
    func didReachTransferStage(_ stage: FWSealStage) {
        FWTransferSeal.reach(stage, in: view)
    }

    func didBreakTransfer() {
        FWTransferSeal.breakSeal(in: view)
    }
}
