import Foundation

enum WalletTransactionHistoryViewFilterMode {
    case multiple
    case disabled
}

struct WalletTransactionHistoryViewModel {
    enum PaginationMode {
        case automatic
        case manual(canViewExplorer: Bool)
    }

    let sections: [WalletTransactionHistorySection]
    let lastChanges: [WalletTransactionHistoryChange]
    let filtering: WalletTransactionHistoryViewFilterMode
    var pagination: PaginationMode = .automatic
}
