import DesignSystem
import IrohaConnect
import SwiftUI
import SolanaConnect
import WalletCore

/// Every scene of Fearless Wallet for macOS: the main window, Settings, the
/// optional menu bar extra, the acknowledgements window and the menu
/// commands. The app target creates it with the wallet services:
///
///     FearlessScenes(services: services)
public struct FearlessScenes: Scene {
    /// Identifier of the main window, for `openWindow(id:)`.
    public static let mainWindowID = "main"
    static let acknowledgementsWindowID = "acknowledgements"

    private let iroha: IrohaConnectModel?
    private let connections: SolanaConnectModel?
    private let tonWebsites: TonWebsitesModel?
    @State private var store: SceneModelStore
    @State private var requests = WebsiteRequestWindow()
    @Environment(\.openWindow) private var openWindow
    static let connectionsWindowID = "website-connections"

    /// Creating the scenes is free of side effects: the app model (which
    /// reads UserDefaults) is built once, when the first scene needs it.
    /// SwiftUI calls this initializer again whenever the app's body is
    /// re-evaluated; building a model each time made launch loop.
    public init(services: WalletServices, connections: SolanaConnectModel? = nil, iroha: IrohaConnectModel? = nil, tonWebsites: TonWebsitesModel? = nil) {
        self.iroha = iroha
        self.tonWebsites = tonWebsites
        self.connections = connections
        _store = State(initialValue: SceneModelStore { AppModel(services: services, connections: connections, iroha: iroha, tonWebsites: tonWebsites) })
    }

    /// For the demo and tests: scenes over an existing model.
    public init(model: AppModel) {
        iroha = model.iroha
        connections = model.connections
        tonWebsites = model.tonWebsites
        _store = State(initialValue: SceneModelStore { model })
    }

    private var app: AppModel { store.model }

    public var body: some Scene {
        Window("Fearless Wallet", id: Self.mainWindowID) {
            RootView(app: app)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { app.start() }
                .onOpenURL { url in
                    if Self.isTonLink(url), let ton = app.tonWebsites {
                        Task { await ton.openFromBrowser(url) }
                        return
                    }
                    switch (url.scheme?.lowercased(), url.host?.lowercased()) {
                    case ("iroha", _), ("irohaconnect", _), ("fearless", "connect"):
                        guard let iroha = app.iroha else { return }
                        Task { await iroha.open(url.absoluteString) }
                    case ("fearless", _), ("wc", _):
                        guard let connections = app.connections else { return }
                        Task { await connections.open(url.absoluteString) }
                    default: break
                    }
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .onChange(of: tonWebsites?.presentation) { presentConnections() }
        .onChange(of: iroha?.presentation) { presentConnections() }
        .onChange(of: connections?.presentation) { presentConnections() }
        .onChange(of: app.route) { if let window = requests.routeChanged(to: app.route) { present(window) } }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            FearlessCommands(app: app)
        }

        Window("Website Connections", id: Self.connectionsWindowID) {
            WebsiteConnectionsView(app: app)
        }
        .defaultSize(width: 590, height: 530)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(app: app)
        }

        MenuBarExtra(isInserted: menuBarExtraInserted) {
            MenuBarPanel(app: app)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Window("Acknowledgements", id: Self.acknowledgementsWindowID) {
            AcknowledgementsView()
        }
        .defaultSize(width: 560, height: 520)
        .windowResizability(.contentSize)
    }

    private func presentConnections() { present(requests.requestArrived(on: app.route)) }

    private func present(_ window: String) {
        openWindow(id: window)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.identifier?.rawValue == window }?.makeKeyAndOrderFront(nil)
    }

    static func isTonLink(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "tc", "fearless-tc": return true
        case "fearless": return url.host?.lowercased() == "ton-connect" || url.path == "/ton-connect"
        default: return false
        }
    }

    private var menuBarExtraInserted: Binding<Bool> {
        let settings = app.settings
        return Binding(
            get: { settings.menuBarExtraEnabled },
            set: { settings.menuBarExtraEnabled = $0 }
        )
    }
}

/// Which window a website's request brings forward. A locked wallet can review nothing: its lock screen comes first,
/// where Touch ID unlocks it, and the request follows. An app that a link just started does not know yet whether
/// it is locked, and waits in the same way.
struct WebsiteRequestWindow {
    private var deferredFrom: RootRoute?

    mutating func requestArrived(on route: RootRoute) -> String {
        switch route {
        case .launching, .locked:
            deferredFrom = route
            return FearlessScenes.mainWindowID
        case .onboarding, .main:
            deferredFrom = nil
            return FearlessScenes.connectionsWindowID
        }
    }

    mutating func routeChanged(to route: RootRoute) -> String? {
        guard let previous = deferredFrom else { return nil }
        switch route {
        case .launching:
            return nil
        case .locked:
            deferredFrom = .locked
            return FearlessScenes.mainWindowID
        case .onboarding:
            // A first launch can land directly on onboarding. Erasing a locked
            // wallet also leads here and must discard its pending request.
            deferredFrom = nil
            return previous == .launching ? FearlessScenes.connectionsWindowID : nil
        case .main:
            deferredFrom = nil
            return FearlessScenes.connectionsWindowID
        }
    }
}

/// Holds the app model for the scenes and builds it on first use.
@MainActor
final class SceneModelStore {
    private let make: () -> AppModel
    private var built: AppModel?

    init(make: @escaping () -> AppModel) {
        self.make = make
    }

    var model: AppModel {
        if let built { return built }
        let model = make()
        built = model
        return model
    }
}
