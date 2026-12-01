import Foundation
import WalletCore

struct SoraIndexedCall: Sendable {
    let block: UInt32
    let hash: String
    let timestamp: Int64
    let from, to: String
    let amount: TokenAmount
    let fee: TokenAmount?
    let success: Bool

    /// Archived SoraMetrics calls encode exact amounts as plain decimal XOR.
    static func amount(decimal value: String) -> TokenAmount? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 18 else { return nil }
        let units = String(parts[0]) + fraction + String(repeating: "0", count: 18 - fraction.count)
        return TokenAmount(units: units, decimals: 18)
    }

    func historyRow(chain: Catalog.Network, wallet: WalletID, address: String, ordinal: UInt32 = 0) -> HistoryRow {
        let outgoing = from == address
        let item = ActivityItem(
            id: "\(chain.id.rawValue)/\(hash)/\(ordinal)", walletID: wallet, assetID: .native(chain.id),
            direction: outgoing && to == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
            counterparty: outgoing ? to : from, amount: amount, fee: outgoing ? fee : nil,
            timestamp: Date(timeIntervalSince1970: Double(timestamp)), status: success ? .success : .failed,
            hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash)
        )
        return HistoryRow(key: .init(timestamp: timestamp, id: hash + String(format: "/%010u", ordinal), block: Int64(block)), item: item)
    }
}
