import UIKit
import SoraFoundation
import SoraKeystore
import SSFModels
import SSFPolkaswap
import SSFPools

enum DeFiFeature: CaseIterable, Hashable {
    case staking
    case nominationPools
    case liquidityPools
    case farming
    case polkamarkt

    var title: String {
        switch self {
        case .staking:
            return NSLocalizedString("earn.staking", value: "Staking", comment: "")
        case .nominationPools:
            return NSLocalizedString("earn.nomination_pools", value: "Nomination pools", comment: "")
        case .liquidityPools:
            return NSLocalizedString("earn.liquidity_pools", value: "Liquidity pools", comment: "")
        case .farming:
            return NSLocalizedString("earn.farming", value: "Farming", comment: "")
        case .polkamarkt:
            return "Polkamarkt"
        }
    }
}

enum DeFiCapabilityState: Equatable {
    case available
    case unavailable(reason: String)

    var isAvailable: Bool {
        if case .available = self {
            return true
        }

        return false
    }

    var reason: String? {
        if case let .unavailable(reason) = self {
            return reason
        }

        return nil
    }
}

struct DeFiCapability: Equatable {
    let feature: DeFiFeature
    let title: String
    let subtitle: String
    let state: DeFiCapabilityState
}

final class DeFiHubViewController: UIViewController {
    private enum Section: Int, CaseIterable {
        case positions
        case opportunities

        var title: String {
            switch self {
            case .positions:
                return NSLocalizedString("earn.your_positions", value: "Your positions", comment: "")
            case .opportunities:
                return NSLocalizedString("ux.explore_earn", value: "Explore ways to earn", comment: "")
            }
        }
    }

    private let wallet: MetaAccountModel
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var capabilities: [DeFiCapability] = []
    private let positionsAggregator: DeFiPositionsAggregator
    private var positionRows: [DeFiHubPositionRow] = [.loadingPositions]
    private var positionsNote: String?
    private var positionsTask: Task<Void, Never>?
    private var poolTransactionTask: Task<Void, Never>?

    init(
        wallet: MetaAccountModel,
        positionsAggregator: DeFiPositionsAggregator? = nil
    ) {
        self.wallet = wallet
        self.positionsAggregator = positionsAggregator ?? DeFiPositionsAggregator {
            DeFiPositionProvidersFactory.providers(for: wallet)
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = MainTabBarDestination.defi.title
        view.backgroundColor = R.color.colorBlack19()
        configureTableView()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .refresh,
            primaryAction: UIAction { [weak self] _ in self?.reloadPositions() }
        )
        navigationItem.rightBarButtonItem?.accessibilityLabel = NSLocalizedString("ux.refresh_positions", value: "Refresh positions", comment: "")
        capabilities = buildCapabilities()
        EventCenter.shared.add(observer: self, dispatchIn: .main)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        capabilities = buildCapabilities()
        tableView.reloadData()
        reloadPositions()
    }

    deinit {
        positionsTask?.cancel()
        poolTransactionTask?.cancel()
    }

    func showStaking() {
        guard let staking = capabilities.first(where: { $0.feature == .staking }) else {
            return
        }

        open(staking)
    }

    func openPolkamarkt(marketId: String? = nil) {
        guard let soraChain = ChainRegistryFacade.sharedRegistry.availableChains.first(where: {
            $0.chainId == PolkamarktConstants.soraChainId
        }) else {
            presentUnavailable(
                DeFiCapability(
                    feature: .polkamarkt,
                    title: DeFiFeature.polkamarkt.title,
                    subtitle: Self.polkamarktInfo,
                    state: .unavailable(reason: Self.soraUnavailableReason)
                )
            )
            return
        }
        let controller = PolkamarktMarketListViewController(
            wallet: wallet,
            chain: soraChain,
            marketId: marketId
        )
        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    private func configureTableView() {
        tableView.backgroundColor = .clear
        tableView.separatorColor = R.color.colorBlurSeparator()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "DeFiCapabilityCell")
        tableView.register(
            DeFiLiquidityPositionCell.self,
            forCellReuseIdentifier: DeFiLiquidityPositionCell.cellIdentifier
        )

        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    private func signingState(
        for chains: [ChainModel],
        missingNetworkReason: String,
        missingAccountReason: String
    ) -> DeFiCapabilityState {
        guard chains.isNotEmpty else {
            return .unavailable(reason: missingNetworkReason)
        }

        let accounts = chains.compactMap { chain -> (ChainModel, ChainAccountResponse)? in
            wallet.fetch(for: chain.accountRequest()).map { (chain, $0) }
        }
        guard accounts.isNotEmpty else {
            return .unavailable(reason: missingAccountReason)
        }

        let canSign = accounts.contains { entry in
            let (chain, account) = entry
            let accountId = account.isChainAccount ? account.accountId : nil
            let keyTag = chain.keystoreTag(metaId: wallet.metaId, accountId: accountId)
            return (try? Keychain().checkKey(for: keyTag)) == true
        }
        return canSign
            ? .available
            : .unavailable(
                reason: NSLocalizedString(
                    "earn.no_signing_key",
                    value: "This wallet is watch-only or uses unsupported hardware/external signing for this action.",
                    comment: ""
                )
            )
    }

    private func reloadPositions() {
        positionsTask?.cancel()
        let aggregator = positionsAggregator
        positionsTask = Task { [weak self] in
            let snapshot = await aggregator.load { [weak self] partial in
                self?.show(partial)
            }
            self?.show(snapshot)
        }
    }

    @MainActor
    private func show(_ snapshot: DeFiPositionsSnapshot) {
        let rows = snapshot.displayRows
        guard !Task.isCancelled, rows != positionRows || snapshot.note != positionsNote else { return }
        positionRows = rows
        positionsNote = snapshot.note
        tableView.reloadSections(IndexSet(integer: Section.positions.rawValue), with: .none)
    }

    private func openPool(_ position: DeFiLiquidityPosition) {
        let chain = position.baseAsset.chain
        guard let controller = LiquidityPoolDetailsAssembly.configureModule(
            assetIdPair: AssetIdPair(
                baseAssetIdCode: position.pool.baseAssetId,
                targetAssetIdCode: position.pool.targetAssetId
            ),
            chain: chain,
            wallet: wallet,
            input: .userPool(
                liquidityPair: position.pool.liquidityPair,
                reserves: nil,
                apyInfo: nil,
                accountPool: position.pool,
                availablePairs: nil
            ),
            didSubmitTransactionClosure: { [weak self] hash in
                self?.reloadPositions(afterTransaction: hash, on: chain)
            }
        )?.view.controller else {
            return
        }
        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    /// Adding or removing liquidity changes the position only once its block is final.
    private func reloadPositions(afterTransaction hash: String, on chain: ChainModel) {
        guard let engine = ChainRegistryFacade.sharedRegistry.getConnection(for: chain.chainId) else { return }
        poolTransactionTask?.cancel()
        poolTransactionTask = Task { [weak self] in
            guard let statuses = try? await SubstrateTransactionObserver(engine: engine)
                .subscribe(transactionHash: hash) else { return }
            do {
                for try await status in statuses {
                    guard case .finalized = status else { continue }
                    self?.reloadPositions()
                    return
                }
            } catch {
                Logger.shared.error("Pool transaction status failed: \(error)")
            }
        }
    }

    private func open(_ capability: DeFiCapability) {
        guard capability.state.isAvailable else {
            presentUnavailable(capability)
            return
        }

        let controller: UIViewController?
        switch capability.feature {
        case .staking:
            controller = StakingMainViewFactory.createView(moduleOutput: nil)?.controller
        case .nominationPools:
            controller = StakingPoolMainAssembly.configureModule(moduleOutput: nil)?.view.controller
        case .liquidityPools:
            guard let soraChain = ChainRegistryFacade.sharedRegistry.availableChains.first(where: { $0.isSora }) else {
                presentUnavailable(capability)
                return
            }
            controller = LiquidityPoolsOverviewAssembly.configureModule(
                wallet: wallet,
                chainId: soraChain.chainId
            )?.view.controller
        case .farming:
            guard let soraChain = ChainRegistryFacade.sharedRegistry.availableChains.first(where: {
                $0.chainId == PolkamarktConstants.soraChainId
            }) else {
                presentUnavailable(capability)
                return
            }
            controller = DemeterFarmingViewController(wallet: wallet, chain: soraChain)
        case .polkamarkt:
            openPolkamarkt()
            return
        }

        guard let controller else {
            presentUnavailable(
                DeFiCapability(
                    feature: capability.feature,
                    title: capability.title,
                    subtitle: capability.subtitle,
                    state: .unavailable(reason: NSLocalizedString(
                        "earn.service_unavailable",
                        value: "The required network service is currently unavailable. Try again after the network reconnects.",
                        comment: ""
                    ))
                )
            )
            return
        }

        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    private func presentUnavailable(_ capability: DeFiCapability) {
        let alert = UIAlertController(
            title: capability.title,
            message: capability.state.reason,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("ux.retry", value: "Try again", comment: ""), style: .default) { [weak self] _ in
            guard let self else { return }
            self.capabilities = self.buildCapabilities()
            self.tableView.reloadData()
            self.reloadPositions()
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("common.cancel", value: "Cancel", comment: ""), style: .cancel))
        present(alert, animated: true)
    }
}

extension DeFiHubViewController {
    private func buildCapabilities() -> [DeFiCapability] {
        let chains = ChainRegistryFacade.sharedRegistry.availableChains
        let stakingChains = chains.filter { $0.assets.contains { $0.staking != nil } }
        let poolChains = chains.filter { $0.options?.contains(.poolStaking) == true }
        let stakingState = signingState(
            for: stakingChains,
            missingNetworkReason: NSLocalizedString(
                "earn.no_staking_network", value: "No supported native staking network is available.", comment: ""
            ),
            missingAccountReason: NSLocalizedString(
                "earn.no_staking_account",
                value: "No staking-capable account is available in this wallet.",
                comment: ""
            )
        )
        let poolsState = signingState(
            for: poolChains,
            missingNetworkReason: NSLocalizedString(
                "earn.no_pool_network", value: "No supported nomination-pool network is available.", comment: ""
            ),
            missingAccountReason: NSLocalizedString(
                "earn.no_pool_account",
                value: "No nomination-pool account is available in this wallet.",
                comment: ""
            )
        )
        let soraChain = chains.first { $0.chainId == PolkamarktConstants.soraChainId }
        let soraState = signingState(
            for: soraChain.map { [$0] } ?? [],
            missingNetworkReason: Self.soraUnavailableReason,
            missingAccountReason: NSLocalizedString(
                "earn.no_sora_account", value: "Add a SORA account to use this feature.", comment: ""
            )
        )
        let soraRuntimeAvailable = soraChain.map {
            ChainRegistryFacade.sharedRegistry.getRuntimeProvider(for: $0.chainId) != nil &&
                ChainRegistryFacade.sharedRegistry.getConnection(for: $0.chainId) != nil
        } ?? false
        let soraMutationState: DeFiCapabilityState = {
            guard soraState.isAvailable else { return soraState }
            return soraRuntimeAvailable
                ? .available
                : .unavailable(reason: NSLocalizedString(
                    "earn.sora_disconnected",
                    value: "The SORA runtime is unavailable. Reconnect before submitting actions.",
                    comment: ""
                ))
        }()

        return [
            DeFiCapability(
                feature: .staking,
                title: DeFiFeature.staking.title,
                subtitle: NSLocalizedString(
                    "earn.staking_info", value: "Native staking across supported networks", comment: ""
                ),
                state: stakingState
            ),
            DeFiCapability(
                feature: .nominationPools,
                title: DeFiFeature.nominationPools.title,
                subtitle: NSLocalizedString(
                    "earn.nomination_pools_info", value: "Join or manage pooled staking positions", comment: ""
                ),
                state: poolsState
            ),
            DeFiCapability(
                feature: .liquidityPools,
                title: DeFiFeature.liquidityPools.title,
                subtitle: ReviewedLiquidityPoolExecutionAuthority.isAvailable
                    ? NSLocalizedString(
                        "earn.liquidity_pools_info",
                        value: "Supply and manage Polkaswap liquidity on SORA",
                        comment: ""
                    )
                    : NSLocalizedString(
                        "earn.liquidity_pools_browse_info",
                        value: "Browse SORA pools · supply and remove actions are currently unavailable",
                        comment: ""
                    ),
                state: soraMutationState
            ),
            DeFiCapability(
                feature: .farming,
                title: DeFiFeature.farming.title,
                subtitle: NSLocalizedString(
                    "earn.farming_info", value: "Demeter farming positions and rewards on SORA", comment: ""
                ),
                state: soraMutationState
            ),
            DeFiCapability(
                feature: .polkamarkt,
                title: DeFiFeature.polkamarkt.title,
                subtitle: Self.polkamarktInfo,
                state: soraChain == nil ? .unavailable(reason: Self.soraUnavailableReason) : .available
            )
        ]
    }

    private static var polkamarktInfo: String {
        NSLocalizedString(
            "earn.polkamarkt_info", value: "SORA prediction markets using KUSD and XOR fees", comment: ""
        )
    }

    private static var soraUnavailableReason: String {
        NSLocalizedString(
            "earn.no_sora_network", value: "SORA Mainnet is not available in the current registry.", comment: ""
        )
    }
}

extension DeFiHubViewController: UITableViewDataSource {
    func numberOfSections(in _: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        Section(rawValue: section) == .positions ? positionRows.count : capabilities.count
    }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    func tableView(_: UITableView, titleForFooterInSection section: Int) -> String? {
        Section(rawValue: section) == .positions ? positionsNote : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if Section(rawValue: indexPath.section) == .positions,
           let liquidity = positionRows[indexPath.row].liquidity,
           let cell = tableView.dequeueReusableCell(
               withIdentifier: DeFiLiquidityPositionCell.cellIdentifier,
               for: indexPath
           ) as? DeFiLiquidityPositionCell {
            cell.bind(viewModel: DeFiLiquidityPositionViewModel(
                position: liquidity,
                currency: wallet.selectedCurrency,
                locale: LocalizationManager.shared.selectedLocale
            ))
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: "DeFiCapabilityCell", for: indexPath)
        var configuration = cell.defaultContentConfiguration()
        configuration.textProperties.numberOfLines = 0
        configuration.secondaryTextProperties.numberOfLines = 0
        configuration.textProperties.color = R.color.colorWhite() ?? .white
        configuration.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        // The same text column as the pool rows.
        configuration.imageProperties.reservedLayoutSize.width = DeFiLiquidityPositionCell.Constants.iconsSize.width
        configuration.imageProperties.maximumSize = CGSize(width: 32, height: 32)
        configuration.imageToTextPadding = DeFiLiquidityPositionCell.Constants.iconsToText

        if Section(rawValue: indexPath.section) == .positions {
            let row = positionRows[indexPath.row]
            configuration.text = row.title
            configuration.secondaryText = row.subtitle
            configuration.image = image(for: row)
            configuration.textProperties.numberOfLines = row.marketId == nil ? 0 : 3
            let canOpen = row.kind == .position && row.feature.flatMap { feature in
                capabilities.first { $0.feature == feature }?.state.isAvailable
            } == true
            cell.accessoryType = canOpen ? .disclosureIndicator : .none
            cell.selectionStyle = canOpen || row.kind == .status ? .default : .none
        } else {
            let capability = capabilities[indexPath.row]
            configuration.text = capability.title
            configuration.secondaryText = capability.state.reason ?? capability.subtitle
            configuration.image = image(for: capability.feature)
            cell.accessoryType = capability.state.isAvailable ? .disclosureIndicator : .none
            cell.selectionStyle = .default
        }

        cell.contentConfiguration = configuration
        cell.backgroundColor = R.color.colorWhite8()
        return cell
    }

    private func image(for row: DeFiHubPositionRow) -> UIImage? {
        switch row.kind {
        case .position: return image(for: row.feature ?? .staking)
        case .loading: return UIImage(systemName: "arrow.triangle.2.circlepath")
        case .status: return UIImage(systemName: "arrow.clockwise")
        case .empty: return UIImage(systemName: "info.circle")
        }
    }

    private func image(for feature: DeFiFeature) -> UIImage? {
        switch feature {
        case .staking:
            return UIImage(systemName: "seal")
        case .nominationPools:
            return UIImage(systemName: "person.3")
        case .liquidityPools:
            return UIImage(systemName: "drop.triangle")
        case .farming:
            return UIImage(systemName: "leaf")
        case .polkamarkt:
            return UIImage(systemName: "chart.xyaxis.line")
        }
    }
}

extension DeFiHubViewController: UITableViewDelegate {
    func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if Section(rawValue: indexPath.section) == .positions, let row = positionRows[safe: indexPath.row] {
            select(row)
            return
        }
        guard Section(rawValue: indexPath.section) == .opportunities else {
            return
        }

        open(capabilities[indexPath.row])
    }

    private func select(_ row: DeFiHubPositionRow) {
        switch row.kind {
        case .position:
            if let liquidity = row.liquidity {
                openPool(liquidity)
            } else if let marketId = row.marketId {
                openPolkamarkt(marketId: marketId)
            } else if let capability = capabilities.first(where: { $0.feature == row.feature }) {
                open(capability)
            }
        case .status:
            reloadPositions()
        case .loading, .empty:
            break
        }
    }
}

extension DeFiHubViewController: EventVisitorProtocol {
    /// Prices often arrive after the pools, so the values are filled in when they do.
    func processPricesUpdated() {
        guard isViewLoaded, positionRows.contains(where: { $0.liquidity != nil }) else { return }
        tableView.reloadSections(IndexSet(integer: Section.positions.rawValue), with: .none)
    }
}
