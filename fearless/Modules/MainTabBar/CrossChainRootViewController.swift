import UIKit
import SoraKeystore
import SSFModels

final class CrossChainRootViewController: UIViewController {
    private enum Section: Int, CaseIterable {
        case routes
        case providers

        var title: String {
            switch self {
            case .routes:
                return "Choose origin"
            case .providers:
                return "Provider coverage"
            }
        }
    }

    private let wallet: MetaAccountModel
    private let providers: [CrossChainRouteProvider]
    private let unavailableRouteInventory: [ReviewedUnavailableCrossChainRouteDefinition]
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var origins: [CrossChainOriginRoute] = []
    private var capabilities: [CrossChainProviderCapability] = []

    init(
        wallet: MetaAccountModel,
        providers: [CrossChainRouteProvider] = CrossChainProviderRegistry.defaultProviders,
        unavailableRouteInventory: [ReviewedUnavailableCrossChainRouteDefinition]? = nil
    ) {
        self.wallet = wallet
        self.providers = providers
        self.unavailableRouteInventory = unavailableRouteInventory ?? providers.flatMap {
            $0.reviewedUnavailableRoutes
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = NSLocalizedString("tab.cross_chain", value: "Cross-chain", comment: "")
        view.backgroundColor = R.color.colorBlack19()
        configureTableView()
        reloadRoutes()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        reloadRoutes()
    }

    private func configureTableView() {
        tableView.backgroundColor = .clear
        tableView.separatorColor = R.color.colorBlurSeparator()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CrossChainOriginCell")

        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    private func reloadRoutes() {
        let chains = ChainRegistryFacade.sharedRegistry.availableChains
        let evaluations = providers.map { provider -> ([CrossChainOriginRoute], CrossChainProviderCapability) in
            let routes = provider.origins(wallet: wallet, chains: chains)
            return (routes, provider.capability(for: routes))
        }
        origins = evaluations.flatMap(\.0)
        capabilities = evaluations.map(\.1)
        tableView.reloadData()
    }

    private func open(_ route: CrossChainOriginRoute) {
        // Opening a reviewed route only discovers assets and quotes fees. The
        // confirmation authorizer separately owns every signing/submission gate.
        guard let module = CrossChainAssembly.configureModule(
            with: route.chainAsset,
            wallet: wallet,
            reviewedRoute: route.reviewedContext
        ) else {
            presentMessage(
                title: NSLocalizedString("cross_chain.no_route", value: "No supported route", comment: ""),
                message: String(
                    format: NSLocalizedString(
                        "cross_chain.no_reviewed_route",
                        value: "A reviewed route could not be created for %@ and %@.",
                        comment: ""
                    ),
                    route.chainAsset.chain.name,
                    route.chainAsset.asset.symbolUppercased
                )
            )
            return
        }

        module.view.controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(module.view.controller, animated: true)
    }

    private func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension CrossChainRootViewController: UITableViewDataSource {
    func numberOfSections(in _: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .routes:
            return max(origins.count + unavailableRouteInventory.count, 1)
        case .providers:
            return capabilities.count + 1
        case .none:
            return 0
        }
    }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CrossChainOriginCell", for: indexPath)
        var configuration = cell.defaultContentConfiguration()
        configuration.textProperties.color = R.color.colorWhite() ?? .white
        configuration.textProperties.numberOfLines = 2
        configuration.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        configuration.secondaryTextProperties.numberOfLines = 0
        cell.backgroundColor = R.color.colorWhite8()

        switch Section(rawValue: indexPath.section) {
        case .routes:
            if let route = origins[safe: indexPath.row] {
                configuration.text = "\(route.chainAsset.chain.name) → \(route.destinationNames.joined(separator: ", ")) · \(route.chainAsset.asset.symbolUppercased)"
                configuration.secondaryText = route.unavailableReason ?? [
                    route.protocolName,
                    "AssetKey: \(route.chainAsset.assetKey.assetId)",
                    "minimum: \(route.minimumDisplay)",
                    "fees: \(route.feeDisplay)",
                    route.estimatedTimeDisplay,
                    route.warnings.first
                ].compactMap { $0 }.joined(separator: " · ")
                configuration.image = R.image.crossChainIcon()
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
                break
            }

            let unavailableIndex = indexPath.row - origins.count
            guard let route = unavailableRouteInventory[safe: unavailableIndex] else {
                configuration.text = "No XCM origins available"
                configuration.secondaryText = ReviewedXcmExecutionAuthority.unavailableReason
                configuration.image = UIImage(systemName: "arrow.triangle.branch")
                cell.accessoryType = .none
                cell.selectionStyle = .none
                cell.contentConfiguration = configuration
                return cell
            }

            configuration.text = "\(route.originNetworkName) → \(route.destinationNetworkName) · \(route.symbol)"
            configuration.secondaryText = [
                route.protocolName,
                "AssetKey: \(route.assetKey.assetId)",
                "route asset: \(route.originRouteAssetId)",
                "minimum: \(route.minimumDisplay)",
                "fees: \(route.feeDisplay)",
                route.estimatedTimeDisplay,
                route.unavailableReason,
                route.warnings.first
            ].compactMap { $0 }.joined(separator: " · ")
            configuration.image = UIImage(systemName: "lock.shield")
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .providers:
            if let capability = capabilities[safe: indexPath.row] {
                configuration.text = capability.displayName
                configuration.secondaryText = capability.isAvailable
                    ? "Reviewed route available"
                    : capability.reason
                configuration.image = UIImage(systemName: capability.isAvailable ? "checkmark.shield" : "xmark.shield")
            } else {
                configuration.text = "Other ecosystems"
                configuration.secondaryText = "TON, Bitcoin, Solana, Iroha and unsupported EVM routes remain unavailable until a reviewed provider is added."
                configuration.image = UIImage(systemName: "info.circle")
            }
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .none:
            break
        }

        cell.contentConfiguration = configuration
        return cell
    }
}

extension CrossChainRootViewController: UITableViewDelegate {
    func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .routes,
              let route = origins[safe: indexPath.row] else {
            return
        }

        open(route)
    }
}
