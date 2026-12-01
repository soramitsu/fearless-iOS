import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

final class PolkamarktMarketDetailViewController: UIViewController {
    enum Section: Int, CaseIterable {
        case network, details, history, trade, claims
    }

    let market: PolkamarktMarket
    let currentBlock: String
    let capabilities: PolkamarktRuntimeCapabilities
    let service: PolkamarktLiveService
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    var history: [PolkamarktHistoryPoint] = []
    var claimable: PolkamarktClaimable?
    var accountCapability: PolkamarktAccountCapability?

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

    func loadSupplementalData() {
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
        controller.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(controller, animated: true)
    }

    func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
