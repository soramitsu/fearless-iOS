import Foundation
import FearlessWalletConnect

protocol WalletConnectActiveSessionsViewModelFactory {
    func createViewModel(
        from sessions: [Session]
    ) -> [WalletConnectActiveSessionsViewModel]
}

final class WalletConnectActiveSessionsViewModelFactoryImpl: WalletConnectActiveSessionsViewModelFactory {
    func createViewModel(
        from sessions: [Session]
    ) -> [WalletConnectActiveSessionsViewModel] {
        sessions.map {
            WalletConnectActiveSessionsViewModel(
                name: $0.peer.shownName,
                host: URL(string: $0.peer.url)?.shownHost,
                icon: RemoteImageViewModel(string: $0.peer.icons.first),
                requiresReconnect: $0.requiresReconnect
            )
        }
    }
}
