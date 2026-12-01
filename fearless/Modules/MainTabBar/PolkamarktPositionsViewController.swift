import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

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
                config
                    .secondaryText =
                    "\(PolkamarktMarketDetailViewController.natural(position.shares)) shares · \(position.status)"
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
