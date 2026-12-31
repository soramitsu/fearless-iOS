import UIKit
import SoraFoundation

final class BalanceLocksDetailViewController: UIViewController, ViewHolder {
    typealias RootViewType = BalanceLocksDetailViewLayout

    // MARK: Private properties

    private let output: BalanceLocksDetailViewOutput
    private let isLegacyCrowdloanContext: Bool

    private var stakingViewModel: BalanceLocksDetailStakingViewModel?
    private var poolViewModel: BalanceLocksDetailPoolViewModel?
    private var liquidityPoolsViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var governanceViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var crowdloanViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var vestingHint: String?
    private var totalViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var assetFrozenViewModel: LocalizableResource<BalanceViewModelProtocol>?
    private var assetBlockedViewModel: LocalizableResource<BalanceViewModelProtocol>?

    // MARK: - Constructor

    init(
        output: BalanceLocksDetailViewOutput,
        isLegacyCrowdloanContext: Bool,
        localizationManager: LocalizationManagerProtocol?
    ) {
        self.output = output
        self.isLegacyCrowdloanContext = isLegacyCrowdloanContext
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Life cycle

    override func loadView() {
        view = BalanceLocksDetailViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        output.didLoad(view: self)
        setupActions()
        applyLocalization()
    }

    // MARK: - Private methods

    private func setupActions() {
        rootView.navigationBar.backButton.addAction { [weak self] in
            self?.output.didTapCloseButton()
        }
    }
}

// MARK: - BalanceLocksDetailViewInput

extension BalanceLocksDetailViewController: BalanceLocksDetailViewInput {
    @MainActor func didReceiveGovernanceLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        governanceViewModel = viewModel

        rootView.governanceView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceiveCrowdloanLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        crowdloanViewModel = viewModel

        rootView.crowdloansView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
        rootView.crowdloansView.isHidden = viewModel == nil
        rootView.crowdloansView.titleLabel.text = isLegacyCrowdloanContext
            ? NSLocalizedString("asset.legacy_crowdloan", value: "Legacy crowdloan", comment: "")
            : NSLocalizedString("asset.vesting", value: "Vesting", comment: "")
        // If there is a vesting hint (parachain/Asset Hub case), show it under the value
        rootView.crowdloansView.valueBottom.text = vestingHint
        rootView.crowdloansView.valueBottom.isHidden = vestingHint == nil
    }

    @MainActor func didReceiveVestingHint(_ hint: String?) async {
        vestingHint = hint
        // Refresh bottom value if view model is already set
        rootView.crowdloansView.valueBottom.text = vestingHint
        rootView.crowdloansView.valueBottom.isHidden = vestingHint == nil
    }

    @MainActor func didReceiveStakingLocksViewModel(_ viewModel: BalanceLocksDetailStakingViewModel?) async {
        stakingViewModel = viewModel

        rootView.stakingStakedRowView.bindBalance(viewModel: viewModel?.stakedViewModel?.value(for: selectedLocale))
        rootView.stakingUnstakingRowView.bindBalance(viewModel: viewModel?.unstakingViewModel?.value(for: selectedLocale))
        rootView.stakingRedeemableRowView.bindBalance(viewModel: viewModel?.redeemableViewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceivePoolLocksViewModel(_ viewModel: BalanceLocksDetailPoolViewModel?) async {
        poolViewModel = viewModel

        rootView.poolsStakedRowView.bindBalance(viewModel: viewModel?.stakedViewModel?.value(for: selectedLocale))
        rootView.poolsUnstakingRowView.bindBalance(viewModel: viewModel?.unstakingViewModel?.value(for: selectedLocale))
        rootView.poolsRedeemableRowView.bindBalance(viewModel: viewModel?.redeemableViewModel?.value(for: selectedLocale))
        rootView.poolsClaimableRowView.bindBalance(viewModel: viewModel?.claimableViewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceiveLiquidityPoolLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        liquidityPoolsViewModel = viewModel

        rootView.liquidityPoolsView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceiveTotalLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        totalViewModel = viewModel

        rootView.totalView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceiveAssetFrozenViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        assetFrozenViewModel = viewModel

        rootView.frozenView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
    }

    @MainActor func didReceiveAssetBlockedViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        assetBlockedViewModel = viewModel

        rootView.blockedView.bindBalance(viewModel: viewModel?.value(for: selectedLocale))
    }
}

// MARK: - Localizable

extension BalanceLocksDetailViewController: Localizable {
    func applyLocalization() {
        guard isViewLoaded else { return }
        rootView.locale = selectedLocale
        Task {
            await didReceiveGovernanceLocksViewModel(governanceViewModel)
            await didReceiveCrowdloanLocksViewModel(crowdloanViewModel)
            await didReceiveStakingLocksViewModel(stakingViewModel)
            await didReceivePoolLocksViewModel(poolViewModel)
            await didReceiveLiquidityPoolLocksViewModel(liquidityPoolsViewModel)
            await didReceiveAssetFrozenViewModel(assetFrozenViewModel)
            await didReceiveAssetBlockedViewModel(assetBlockedViewModel)
            await didReceiveTotalLocksViewModel(totalViewModel)
        }
    }
}
