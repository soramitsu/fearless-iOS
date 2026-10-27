import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

final class PolkamarktMarketListViewController: UIViewController, UISearchResultsUpdating {
    private enum Section: Int, CaseIterable { case open, finalized }

    private let service: PolkamarktLiveService
    private let initialMarketId: String?
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let activity = UIActivityIndicatorView(style: .medium)
    private var snapshot: PolkamarktSnapshot?
    private var query = ""
    private var openedInitialMarket = false

    init(wallet: MetaAccountModel, chain: ChainModel, marketId: String? = nil) {
        service = PolkamarktLiveService(wallet: wallet, chain: chain)
        initialMarketId = marketId
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Polkamarkt"
        view.backgroundColor = R.color.colorBlack19()
        configureTable()
        configureSearch()
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Positions", style: .plain, target: self, action: #selector(openPositions)),
            UIBarButtonItem(customView: activity)
        ]
        reload()
    }

    func updateSearchResults(for searchController: UISearchController) {
        query = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        tableView.reloadData()
    }

    private func configureTable() {
        tableView.backgroundColor = .clear
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "PolkamarktMarket")
        let header = UILabel(frame: CGRect(x: 0, y: 0, width: 1, height: 62))
        header.text = "  SORA prediction markets · KUSD collateral · XOR network fees"
        header.textColor = R.color.colorLightGray()
        header.font = .systemFont(ofSize: 13, weight: .medium)
        header.numberOfLines = 2
        tableView.tableHeaderView = header
        view.addSubview(tableView)
        tableView.snp.makeConstraints { $0.edges.equalToSuperview() }
    }

    private func configureSearch() {
        let controller = UISearchController(searchResultsController: nil)
        controller.obscuresBackgroundDuringPresentation = false
        controller.searchResultsUpdater = self
        controller.searchBar.placeholder = "Search title, category, or market ID"
        navigationItem.searchController = controller
        definesPresentationContext = true
    }

    private func reload() {
        activity.startAnimating()
        Task { [weak self] in
            guard let self else { return }
            do {
                let value = try await service.snapshot()
                await MainActor.run {
                    self.snapshot = value
                    self.activity.stopAnimating()
                    self.tableView.reloadData()
                    self.openInitialMarketIfNeeded()
                }
            } catch {
                await MainActor.run {
                    self.activity.stopAnimating()
                    self.presentMessage(title: "Polkamarkt unavailable", message: error.localizedDescription)
                }
            }
        }
    }

    private func filteredMarkets(for section: Section) -> [PolkamarktMarket] {
        guard let snapshot else { return [] }
        return snapshot.markets.filter { market in
            let isOpen = market.displayStatus(currentBlock: snapshot.currentBlock).isOpen
            guard (section == .open) == isOpen else { return false }
            guard query.isNotEmpty else { return true }
            let value = [market.marketId, market.title, market.category].joined(separator: " ")
            return value.localizedCaseInsensitiveContains(query)
        }
    }

    private func openInitialMarketIfNeeded() {
        guard !openedInitialMarket,
              let initialMarketId,
              let market = snapshot?.markets.first(where: { $0.marketId == initialMarketId }) else { return }
        openedInitialMarket = true
        open(market)
    }

    private func open(_ market: PolkamarktMarket) {
        guard let snapshot else { return }
        let controller = PolkamarktMarketDetailViewController(
            market: market,
            currentBlock: snapshot.currentBlock,
            capabilities: snapshot.capabilities,
            service: service
        )
        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    @objc private func openPositions() {
        let controller = PolkamarktPositionsViewController(service: service)
        controller.hidesBottomBarWhenPushed = false
        navigationController?.pushViewController(controller, animated: true)
    }

    private func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension PolkamarktMarketListViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int { Section.allCases.count }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let section = Section(rawValue: section) else { return nil }
        return section == .open ? "Open markets" : "Closed and resolved"
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let section = Section(rawValue: section) else { return 0 }
        let count = filteredMarkets(for: section).count
        return section == .open ? max(count, 1) : count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "PolkamarktMarket", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.textProperties.color = R.color.colorWhite() ?? .white
        config.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        cell.backgroundColor = R.color.colorWhite8()

        guard let section = Section(rawValue: indexPath.section),
              let market = filteredMarkets(for: section)[safe: indexPath.row] else {
            config.text = snapshot == nil ? "Loading markets…" : "No active markets"
            config.secondaryText = "Closed markets and positions remain available below."
            cell.selectionStyle = .none
            cell.accessoryType = .none
            cell.contentConfiguration = config
            return cell
        }

        let probability = market.yesProbability.flatMap { Decimal(string: $0) }.map {
            "YES \(NSDecimalNumber(decimal: $0 * 100).stringValue)%"
        } ?? "Probability unavailable"
        config.text = market.title
        config.secondaryText = "#\(market.marketId) · \(market.category) · \(probability) · KUSD"
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.contentConfiguration = config
        return cell
    }

    func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let section = Section(rawValue: indexPath.section),
              let market = filteredMarkets(for: section)[safe: indexPath.row] else { return }
        open(market)
    }
}

final class PolkamarktMarketDetailViewController: UIViewController {
    private enum Section: Int, CaseIterable {
        case network, details, history, trade, claims
    }

    private let market: PolkamarktMarket
    private let currentBlock: String
    private let capabilities: PolkamarktRuntimeCapabilities
    private let service: PolkamarktLiveService
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var history: [PolkamarktHistoryPoint] = []
    private var claimable: PolkamarktClaimable?
    private var accountCapability: PolkamarktAccountCapability?

    init(
        market: PolkamarktMarket,
        currentBlock: String,
        capabilities: PolkamarktRuntimeCapabilities,
        service: PolkamarktLiveService
    ) {
        self.market = market
        self.currentBlock = currentBlock
        self.capabilities = capabilities
        self.service = service
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Market #\(market.marketId)"
        view.backgroundColor = R.color.colorBlack19()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .action,
            target: self,
            action: #selector(shareMarket)
        )
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "PolkamarktDetail")
        view.addSubview(tableView)
        tableView.snp.makeConstraints { $0.edges.equalToSuperview() }
        loadSupplementalData()
    }

    private func loadSupplementalData() {
        Task { [weak self] in
            guard let self else { return }
            async let history = service.history(marketId: market.marketId)
            async let claimable = service.claimable(marketId: market.marketId)
            async let accountCapability = service.accountCapability()
            let values = await(history, claimable, accountCapability)
            await MainActor.run {
                self.history = values.0
                self.claimable = values.1
                self.accountCapability = values.2
                self.tableView.reloadData()
            }
        }
    }

    @objc private func shareMarket() {
        var components = URLComponents()
        components.scheme = "fearless"
        components.host = "defi"
        components.path = "/polkamarkt/\(market.marketId)"
        guard let url = components.url else { return }
        let controller = UIActivityViewController(
            activityItems: [market.title, url],
            applicationActivities: nil
        )
        present(controller, animated: true)
    }

    private func requestTrade(isBuy: Bool, outcome: PolkamarktOutcome) {
        guard market.displayStatus(currentBlock: currentBlock).isOpen else {
            presentMessage(title: "Market closed", message: "This market is closed at the current SORA block.")
            return
        }
        guard capabilities.canTrade else {
            presentMessage(
                title: "Trading unavailable",
                message: capabilities.tradingUnavailableReason ?? "No supported runtime route is available."
            )
            return
        }
        guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
            presentMessage(title: "Actions paused", message: PolkamarktServiceError.actionsPaused.localizedDescription)
            return
        }
        guard let accountCapability else {
            presentMessage(
                title: "Balances unavailable",
                message: "Wait for the current SORA KUSD and XOR balances to finish loading."
            )
            return
        }
        let initialCollateralRequirement = isBuy ? BigUInt(1) : nil
        if let reason = accountCapability.failureReason(requiredCollateral: initialCollateralRequirement) {
            presentMessage(title: "Action unavailable", message: reason)
            return
        }
        guard let rpc = service.rpcClient,
              let mutationService = PolkamarktMutationService(
                  wallet: service.wallet,
                  chain: service.chain,
                  capabilities: capabilities
              ) else {
            presentMessage(title: "Cannot sign", message: PolkamarktServiceError.watchOnly.localizedDescription)
            return
        }

        let alert = UIAlertController(
            title: isBuy ? "Buy \(outcome.rawValue)" : "Sell \(outcome.rawValue)",
            message: isBuy ? "Enter KUSD collateral." : "Enter outcome shares.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.keyboardType = .decimalPad
            field.placeholder = isBuy ? "KUSD amount" : "Share amount"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Get quote", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let text = alert?.textFields?.first?.text,
                  let decimal = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                  decimal > .zero,
                  let planks = decimal.toSubstrateAmount(precision: Int16(PolkamarktConstants.precision)) else {
                self?.presentMessage(title: "Invalid amount", message: "Enter a positive decimal amount.")
                return
            }
            Task {
                do {
                    let (mutation, quoteSummary) = try await Self.tradeQuote(
                        isBuy: isBuy, marketId: self.market.marketId, outcome: outcome, planks: planks, rpc: rpc
                    )
                    let fee = try await mutationService.estimateFee(for: mutation)
                    await MainActor.run {
                        self.confirm(
                            mutation: mutation,
                            mutationService: mutationService,
                            requiredFee: BigUInt(fee.fee, radix: 10) ?? .zero,
                            summary: "\(quoteSummary)\nSORA network fee: \(Self.natural(fee.fee)) XOR"
                        )
                    }
                } catch {
                    await MainActor.run {
                        self.presentMessage(title: "Quote unavailable", message: error.localizedDescription)
                    }
                }
            }
        })
        present(alert, animated: true)
    }

    private func confirm(
        mutation: PolkamarktMutation,
        mutationService: PolkamarktMutationService,
        requiredFee: BigUInt,
        summary: String
    ) {
        let alert = UIAlertController(
            title: "Confirm on SORA",
            message: "KUSD collateral · XOR fees\n\n\(summary)",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Confirm", style: .default) { [weak self] _ in
            Task {
                do {
                    guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
                        throw PolkamarktServiceError.actionsPaused
                    }
                    guard let self else { return }
                    let capability = await self.service.accountCapability()
                    if let reason = capability.failureReason(
                        requiredCollateral: mutation.requiredCollateral,
                        requiredFee: requiredFee
                    ) {
                        throw PolkamarktServiceError.unavailable(reason)
                    }
                    let hash = try await mutationService.submit(mutation)
                    await MainActor.run {
                        self.presentMessage(title: "Submitted", message: "SORA extrinsic \(hash)")
                    }
                } catch {
                    await MainActor.run {
                        self?.presentMessage(title: "Transaction failed", message: error.localizedDescription)
                    }
                }
            }
        })
        present(alert, animated: true)
    }

    private func requestClaim(creator: Bool) {
        guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
            presentMessage(title: "Actions paused", message: PolkamarktServiceError.actionsPaused.localizedDescription)
            return
        }
        guard let accountCapability else {
            presentMessage(
                title: "Balances unavailable",
                message: "Wait for the current SORA KUSD and XOR balances to finish loading."
            )
            return
        }
        if let reason = accountCapability.failureReason() {
            presentMessage(title: "Claim unavailable", message: reason)
            return
        }
        guard let claimable else {
            presentMessage(title: "Claim unavailable", message: "No authoritative runtime claim is available for this account.")
            return
        }
        let amount = creator ? claimable.creatorFees : claimable.effectiveTraderPayout
        guard (BigUInt(amount, radix: 10) ?? .zero) > .zero else {
            presentMessage(title: "Nothing to claim", message: "The runtime reports no claimable KUSD for this action.")
            return
        }
        guard !creator || claimable.isCreator else {
            presentMessage(title: "Creator claim unavailable", message: "This SORA account is not the market creator.")
            return
        }
        guard let mutationService = PolkamarktMutationService(
            wallet: service.wallet,
            chain: service.chain,
            capabilities: capabilities
        ) else {
            presentMessage(title: "Cannot sign", message: PolkamarktServiceError.watchOnly.localizedDescription)
            return
        }
        let mutation: PolkamarktMutation = creator
            ? .claimCreator(marketId: market.marketId)
            : .claimTrader(marketId: market.marketId)

        Task {
            do {
                let fee = try await mutationService.estimateFee(for: mutation)
                await MainActor.run {
                    self.confirm(
                        mutation: mutation,
                        mutationService: mutationService,
                        requiredFee: BigUInt(fee.fee, radix: 10) ?? .zero,
                        summary: "Claim \(Self.natural(amount)) KUSD\nSORA network fee: \(Self.natural(fee.fee)) XOR"
                    )
                }
            } catch {
                await MainActor.run {
                    self.presentMessage(title: "Claim unavailable", message: error.localizedDescription)
                }
            }
        }
    }

    private func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    static func tradeQuote(
        isBuy: Bool,
        marketId: String,
        outcome: PolkamarktOutcome,
        planks: BigUInt,
        rpc: PolkamarktRPCClient
    ) async throws -> (mutation: PolkamarktMutation, summary: String) {
        let mutation: PolkamarktMutation
        let quoteSummary: String
        if isBuy {
            let quote = try await rpc.quoteBuy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: planks.description
            )
            let minimum = ((BigUInt(quote.sharesOut, radix: 10) ?? .zero) * 99 / 100).description
            mutation = .buy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: quote.collateralIn,
                minSharesOut: minimum
            )
            quoteSummary = "Receive about \(Self.natural(quote.sharesOut)) shares\nMarket fee: \(Self.natural(quote.feeAmount)) KUSD"
        } else {
            let quote = try await rpc.quoteSell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: planks.description
            )
            let minimum = ((BigUInt(quote.collateralOut, radix: 10) ?? .zero) * 99 / 100).description
            mutation = .sell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: quote.sharesIn,
                minCollateralOut: minimum
            )
            quoteSummary = "Receive about \(Self.natural(quote.collateralOut)) KUSD\nMarket fee: \(Self.natural(quote.feeAmount)) KUSD"
        }
        return (mutation, quoteSummary)
    }

    static func natural(_ planks: String) -> String {
        guard let value = BigUInt(planks, radix: 10),
              let decimal = Decimal.fromSubstrateAmount(value, precision: Int16(PolkamarktConstants.precision)) else {
            return planks
        }
        return NSDecimalNumber(decimal: decimal).stringValue
    }
}

extension PolkamarktMarketDetailViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int { Section.allCases.count }

    func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .network: return "Network and collateral"
        case .details: return market.title
        case .history: return "YES probability history"
        case .trade: return "Trade"
        case .claims: return "Claims"
        case .none: return nil
        }
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .network: return 1
        case .details: return 4
        case .history: return max(min(history.count, 5), 1)
        case .trade: return 4
        case .claims: return 2
        case .none: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "PolkamarktDetail", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.textProperties.color = R.color.colorWhite() ?? .white
        config.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        cell.backgroundColor = R.color.colorWhite8()
        cell.accessoryType = .none
        cell.selectionStyle = .none

        switch Section(rawValue: indexPath.section) {
        case .network:
            config.text = "SORA · KUSD collateral · XOR fees"
            if let accountCapability,
               let collateral = accountCapability.collateralSpendable,
               let fee = accountCapability.feeSpendable {
                config.secondaryText = "Spendable: \(Self.natural(collateral.description)) KUSD · \(Self.natural(fee.description)) XOR"
            } else if let reason = accountCapability?.failureReason() {
                config.secondaryText = reason
            } else {
                config.secondaryText = capabilities.tradingUnavailableReason ?? "Loading authoritative SORA balances…"
            }
        case .details:
            let rows: [(String, String)] = [
                ("Status", market.displayStatus(currentBlock: currentBlock).rawValue.capitalized),
                ("Category", market.category),
                ("YES probability", market.yesProbability.map { "\((Decimal(string: $0) ?? .zero) * 100)%" } ?? "Unavailable"),
                ("Liquidity", "\(market.liquidityUSD) KUSD")
            ]
            config.text = rows[indexPath.row].0
            config.secondaryText = rows[indexPath.row].1
        case .history:
            guard let point = Array(history.suffix(5))[safe: indexPath.row] else {
                config.text = "Probability history unavailable"
                config.secondaryText = "The indexer has not returned snapshots for this market."
                break
            }
            config.text = "Block \(point.blockHeight ?? "—")"
            config.secondaryText = "YES \((Decimal(string: point.probability) ?? .zero) * 100)%"
        case .trade:
            let rows = ["Buy YES with KUSD", "Buy NO with KUSD", "Sell YES for KUSD", "Sell NO for KUSD"]
            config.text = rows[indexPath.row]
            config.secondaryText = capabilities.canTrade ? "Quote from the SORA runtime" : capabilities.tradingUnavailableReason
            cell.accessoryType = capabilities.canTrade ? .disclosureIndicator : .none
            cell.selectionStyle = .default
        case .claims:
            let creator = indexPath.row == 1
            let amount = creator ? claimable?.creatorFees : claimable?.effectiveTraderPayout
            config.text = creator ? "Claim creator fees" : "Claim trader payout"
            config.secondaryText = amount.map { "\(Self.natural($0)) KUSD · fee paid in XOR" } ??
                (creator ? "Requires creator claim runtime capability" : "Uses claimable payout or trader payout fallback")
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
        switch Section(rawValue: indexPath.section) {
        case .trade:
            let isBuy = indexPath.row < 2
            let outcome: PolkamarktOutcome = indexPath.row.isMultiple(of: 2) ? .yes : .no
            requestTrade(isBuy: isBuy, outcome: outcome)
        case .claims:
            requestClaim(creator: indexPath.row == 1)
        default:
            break
        }
    }
}

final class PolkamarktPositionsViewController: UITableViewController {
    private enum Section: Int, CaseIterable { case positions, activity }

    private let service: PolkamarktLiveService
    private var positions: [PolkamarktPosition] = []
    private var trades: [PolkamarktTrade] = []

    init(service: PolkamarktLiveService) {
        self.service = service
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Positions & activity"
        tableView.backgroundColor = R.color.colorBlack19()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "PolkamarktPosition")
        let header = UILabel(frame: CGRect(x: 0, y: 0, width: 1, height: 56))
        header.text = "  SORA positions · values in KUSD · claims pay XOR fees"
        header.textColor = R.color.colorLightGray()
        header.numberOfLines = 2
        header.font = .systemFont(ofSize: 13, weight: .medium)
        tableView.tableHeaderView = header

        Task { [weak self] in
            guard let self else { return }
            let activity = await service.indexedActivity()
            await MainActor.run {
                self.positions = activity.positions
                self.trades = activity.trades
                self.tableView.reloadData()
            }
        }
    }

    override func numberOfSections(in _: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section) == .positions ? "Your positions" : "Indexed trade activity"
    }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        Section(rawValue: section) == .positions ? max(positions.count, 1) : max(trades.count, 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "PolkamarktPosition", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.textProperties.color = R.color.colorWhite() ?? .white
        config.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        cell.backgroundColor = R.color.colorWhite8()
        if Section(rawValue: indexPath.section) == .positions {
            if let position = positions[safe: indexPath.row] {
                config.text = "Market #\(position.marketId) · \(position.outcome.uppercased())"
                config.secondaryText = "\(PolkamarktMarketDetailViewController.natural(position.shares)) shares · \(position.status)"
            } else {
                config.text = "No Polkamarkt positions"
                config.secondaryText = "Positions will appear after an indexed SORA trade."
            }
        } else if let trade = trades[safe: indexPath.row] {
            config.text = "\(trade.side.capitalized) \(trade.outcome.uppercased()) · market #\(trade.marketId)"
            config.secondaryText = "\(PolkamarktMarketDetailViewController.natural(trade.collateral)) KUSD · " +
                "\(PolkamarktMarketDetailViewController.natural(trade.sharesOut)) shares · fee " +
                "\(PolkamarktMarketDetailViewController.natural(trade.fee)) KUSD · block \(trade.blockNumber)"
        } else {
            config.text = "No indexed trade activity"
            config.secondaryText = "Completed buys and sells appear here when the indexer catches up."
        }
        cell.contentConfiguration = config
        return cell
    }
}
