import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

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
        case .network: configureNetwork(&config, cell: cell, row: indexPath.row)
        case .details: configureDetails(&config, cell: cell, row: indexPath.row)
        case .history: configureHistory(&config, cell: cell, row: indexPath.row)
        case .trade: configureTrade(&config, cell: cell, row: indexPath.row)
        case .claims: configureClaims(&config, cell: cell, row: indexPath.row)
        case .none: break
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

    private func configureNetwork(_ config: inout UIListContentConfiguration, cell _: UITableViewCell, row _: Int) {
        config.text = "SORA · KUSD collateral · XOR fees"
        if let accountCapability,
           let collateral = accountCapability.collateralSpendable,
           let fee = accountCapability.feeSpendable {
            config
                .secondaryText =
                "Spendable: \(Self.natural(collateral.description)) KUSD · \(Self.natural(fee.description)) XOR"
        } else if let reason = accountCapability?.failureReason() {
            config.secondaryText = reason
        } else {
            config.secondaryText = capabilities.tradingUnavailableReason ?? "Loading authoritative SORA balances…"
        }
    }

    private func configureDetails(_ config: inout UIListContentConfiguration, cell _: UITableViewCell, row: Int) {
        let rows: [(String, String)] = [
            ("Status", market.displayStatus(currentBlock: currentBlock).rawValue.capitalized),
            ("Category", market.category),
            ("YES probability", PolkamarktDisplayFormatting.probability(market.yesProbability) ?? "Unavailable"),
            ("Liquidity", "\(market.liquidityUSD) USD")
        ]
        config.text = rows[row].0
        config.secondaryText = rows[row].1
    }

    private func configureHistory(_ config: inout UIListContentConfiguration, cell _: UITableViewCell, row: Int) {
        guard let point = Array(history.suffix(5))[safe: row] else {
            config.text = "Probability history unavailable"
            config.secondaryText = "The indexer has not returned snapshots for this market."
            return
        }
        config.text = "Block \(point.blockHeight ?? "—")"
        config.secondaryText = PolkamarktDisplayFormatting.probability(point.probability).map {
            "YES \($0)"
        } ?? "Probability unavailable"
    }

    private func configureTrade(_ config: inout UIListContentConfiguration, cell: UITableViewCell, row: Int) {
        let rows = ["Buy YES with KUSD", "Buy NO with KUSD", "Sell YES for KUSD", "Sell NO for KUSD"]
        config.text = rows[row]
        config.secondaryText = capabilities.canTrade ? "Quote from the SORA runtime" : capabilities
            .tradingUnavailableReason
        cell.accessoryType = capabilities.canTrade ? .disclosureIndicator : .none
        cell.selectionStyle = .default
    }

    private func configureClaims(_ config: inout UIListContentConfiguration, cell: UITableViewCell, row: Int) {
        let creator = row == 1
        let amount = creator ? claimable?.creatorFees : claimable?.effectiveTraderPayout
        config.text = creator ? "Claim creator fees" : "Claim trader payout"
        config.secondaryText = amount.map { "\(Self.natural($0)) KUSD · fee paid in XOR" } ??
            (
                creator ? "Requires creator claim runtime capability" :
                    "Uses claimable payout or trader payout fallback"
            )
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
    }
}
