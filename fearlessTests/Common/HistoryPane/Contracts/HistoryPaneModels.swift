import UIKit
@testable import fearless

enum HistoryPaneModels {
    static func row(
        _ identifier: String,
        status: AssetTransactionStatus = .commited,
        incoming: Bool = true,
        icon: UIImage? = nil,
        statusIcon: UIImage? = nil
    ) -> WalletTransactionHistoryCellViewModel {
        WalletTransactionHistoryCellViewModel(
            transaction: AssetTransactionData(
                transactionId: identifier, status: status, assetId: "DOT", peerId: identifier,
                peerFirstName: nil, peerLastName: nil, peerName: identifier, details: "Transfer",
                amount: .init(value: 1), fees: [], timestamp: 100, type: "TRANSFER", reason: nil, context: nil
            ),
            address: "Address \(identifier)",
            icon: icon,
            transactionType: "Transfer \(identifier)",
            amountString: "\(identifier) DOT",
            timeString: "Time \(identifier)",
            statusIcon: statusIcon,
            status: status,
            incoming: incoming,
            imageViewModel: nil
        )
    }

    static func section(_ title: String, _ identifiers: [String]) -> WalletTransactionHistorySection {
        WalletTransactionHistorySection(title: title, items: identifiers.map { row($0) })
    }
}
