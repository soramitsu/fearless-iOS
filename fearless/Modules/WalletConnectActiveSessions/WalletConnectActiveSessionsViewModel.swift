import Foundation

struct WalletConnectActiveSessionsViewModel {
    let name: String
    let host: String?
    let icon: ImageViewModelProtocol?
    var requiresReconnect = false
}
