import SwiftUI
import IrohaConnect
import SolanaConnect
import WalletCore
import WalletEngine
import WalletUI

/// Composition root: the live wallet engine behind the SwiftUI interface.
@main
struct FearlessMacApp: App {
    private let services: WalletServices
    private let tonWebsites: TonWebsitesModel
    private let iroha: IrohaConnectModel
    private let connections: SolanaConnectModel

    init() {
        let configuration = AppEnvironment.engineConfiguration()
        services = WalletEngineFactory.makeLiveServices(configuration: configuration)
        #if DEBUG
        let profile = AppEnvironment.sanitizedProfile(ProcessInfo.processInfo.environment["FEARLESS_STORAGE_PROFILE"])
        #else
        let profile: String? = nil
        #endif
        tonWebsites = TonWebsitesModel(services: services, profile: profile)
        iroha = IrohaConnectModel(services: services)
        connections = SolanaConnectModel(services: services, profile: profile)
    }

    var body: some Scene {
        FearlessScenes(services: services, connections: connections, iroha: iroha, tonWebsites: tonWebsites)
    }
}
