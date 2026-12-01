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

    convenience init(wallet: MetaAccountModel, chain: ChainModel, marketId: String? = nil) {
        self.init(service: PolkamarktLiveService(wallet: wallet, chain: chain), marketId: marketId)
    }

    init(service: PolkamarktLiveService, marketId: String? = nil) {
        self.service = service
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

        let probability = PolkamarktDisplayFormatting.probability(market.yesProbability).map {
            "YES \($0)"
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
