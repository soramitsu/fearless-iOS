import SSFModels
import UIKit

final class DemeterFarmingViewController: UIViewController {
    private enum Section: Int, CaseIterable { case positions, pools }

    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let service: DemeterRuntimeSnapshotProviding?
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let activity = UIActivityIndicatorView(style: .medium)
    private var snapshot: DemeterSnapshot?
    private var reloadRequestId = UUID()

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        service: DemeterRuntimeSnapshotProviding? = nil
    ) {
        self.wallet = wallet
        self.chain = chain
        self.service = service ?? DemeterRuntimeService(wallet: wallet, chain: chain)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Demeter Farming"
        view.backgroundColor = R.color.colorBlack19()
        tableView.backgroundColor = .clear
        tableView.delegate = self
        tableView.dataSource = self
        tableView.refreshControl = UIRefreshControl()
        tableView.refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "DemeterPool")
        let header = UILabel(frame: CGRect(x: 0, y: 0, width: 1, height: 54))
        header.text = "  SORA Demeter pools · network fees paid in XOR"
        header.textColor = R.color.colorLightGray()
        header.font = .systemFont(ofSize: 13, weight: .medium)
        tableView.tableHeaderView = header
        view.addSubview(tableView)
        tableView.snp.makeConstraints { $0.edges.equalToSuperview() }
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: activity)
        reload()
    }

    @objc private func reload() {
        guard let service else {
            presentMessage(
                title: "Demeter unavailable",
                message: "Connect to SORA Mainnet to discover Demeter farms."
            )
            return
        }
        let requestId = UUID()
        reloadRequestId = requestId
        activity.startAnimating()
        Task { [weak self] in
            do {
                let value = try await service.snapshot()
                await MainActor.run {
                    guard let self, self.reloadRequestId == requestId else { return }
                    self.snapshot = value
                    self.activity.stopAnimating()
                    self.tableView.refreshControl?.endRefreshing()
                    self.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.reloadRequestId == requestId else { return }
                    self.activity.stopAnimating()
                    self.tableView.refreshControl?.endRefreshing()
                    self.presentMessage(title: "Demeter unavailable", message: error.localizedDescription)
                }
            }
        }
    }

    private func activePositions() -> [DemeterAccountPosition] {
        snapshot?.positions.filter(\.isActive) ?? []
    }

    private func visiblePools() -> [DemeterPool] {
        guard let snapshot else { return [] }
        let identitiesWithPositions = Set(snapshot.positions.filter(\.isActive).map(\.identity))
        return snapshot.pools.filter { !$0.isRemoved || identitiesWithPositions.contains($0.identity) }.sorted {
            let lhsPosition = identitiesWithPositions.contains($0.identity)
            let rhsPosition = identitiesWithPositions.contains($1.identity)
            if lhsPosition != rhsPosition { return lhsPosition && !rhsPosition }
            let lhsApr = DemeterFormatting.apr(
                pool: $0,
                token: snapshot.rewardTokens[$0.identity.rewardAssetId.lowercased()],
                wallet: wallet,
                chain: chain
            ) ?? .zero
            let rhsApr = DemeterFormatting.apr(
                pool: $1,
                token: snapshot.rewardTokens[$1.identity.rewardAssetId.lowercased()],
                wallet: wallet,
                chain: chain
            ) ?? .zero
            return lhsApr > rhsApr
        }
    }

    private func open(pool: DemeterPool) {
        guard let snapshot else { return }
        let position = snapshot.positions.first { $0.identity == pool.identity }
        let controller = DemeterPoolDetailViewController(
            wallet: wallet,
            chain: chain,
            pool: pool,
            token: snapshot.rewardTokens[pool.identity.rewardAssetId.lowercased()],
            position: position,
            capabilities: snapshot.capabilities,
            onMutation: { [weak self] in self?.reload() }
        )
        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    private func positionDescription(_ position: DemeterAccountPosition) -> String {
        let deposited = DemeterFormatting.naturalString(
            position.pooledTokens, assetId: position.identity.poolAssetId, chain: chain
        )
        let rewards = DemeterFormatting.naturalString(
            position.rewards, assetId: position.identity.rewardAssetId, chain: chain
        )
        let rewardSymbol = DemeterFormatting.symbol(for: position.identity.rewardAssetId, in: chain)
        return "Deposited \(deposited) · Rewards \(rewards) \(rewardSymbol)"
    }

    private func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension DemeterFarmingViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int { Section.allCases.count }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section) == .positions ? "Your positions" : "Farms and staking"
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .positions: return max(activePositions().count, 1)
        case .pools: return max(visiblePools().count, 1)
        case .none: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "DemeterPool", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.textProperties.color = R.color.colorWhite() ?? .white
        config.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        cell.backgroundColor = R.color.colorWhite8()
        cell.accessoryType = .none
        cell.selectionStyle = .none

        switch Section(rawValue: indexPath.section) {
        case .positions:
            guard let position = activePositions()[safe: indexPath.row],
                  let pool = snapshot?.pools.first(where: { $0.identity == position.identity }) else {
                config.text = "No active Demeter positions"
                config.secondaryText = wallet.fetch(for: chain.accountRequest()) == nil
                    ? "Add a SORA account to see positions and sign actions."
                    : "Positive deposits and unclaimed rewards appear here."
                break
            }
            let poolSymbol = DemeterFormatting.symbol(for: position.identity.poolAssetId, in: chain)
            config.text = "\(pool.identity.isFarm ? "Farm" : "Stake") \(poolSymbol)"
            config.secondaryText = positionDescription(position)
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        case .pools:
            guard let pool = visiblePools()[safe: indexPath.row] else {
                config.text = snapshot?.capabilities.unavailableReason ?? "No Demeter pools"
                config.secondaryText = "Closed pools remain visible when this wallet has a position."
                break
            }
            let poolSymbol = DemeterFormatting.symbol(for: pool.identity.poolAssetId, in: chain)
            let rewardSymbol = DemeterFormatting.symbol(for: pool.identity.rewardAssetId, in: chain)
            let token = snapshot?.rewardTokens[pool.identity.rewardAssetId.lowercased()]
            let apr = DemeterFormatting.apr(pool: pool, token: token, wallet: wallet, chain: chain)
            let tvl = DemeterFormatting.tvl(pool: pool, wallet: wallet, chain: chain)
            config.text = "\(pool.identity.isFarm ? "Farm" : "Stake") \(poolSymbol) → \(rewardSymbol)"
            let aprText = apr.map {
                "\(NSDecimalNumber(decimal: $0).rounding(accordingToBehavior: nil))%"
            } ?? "Price unavailable"
            let poolAmount = DemeterFormatting.naturalString(
                pool.totalTokensInPool, assetId: pool.identity.poolAssetId, chain: chain
            )
            let tvlText = tvl.map { "$\(NSDecimalNumber(decimal: $0).stringValue)" } ?? "\(poolAmount) \(poolSymbol)"
            config.secondaryText = "APR \(aprText) · TVL \(tvlText)"
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        case .none:
            break
        }
        cell.contentConfiguration = config
        return cell
    }

    func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let pool: DemeterPool?
        switch Section(rawValue: indexPath.section) {
        case .positions:
            guard let position = activePositions()[safe: indexPath.row] else { return }
            pool = snapshot?.pools.first { $0.identity == position.identity }
        case .pools:
            pool = visiblePools()[safe: indexPath.row]
        case .none:
            return
        }
        if let pool { open(pool: pool) }
    }
}
