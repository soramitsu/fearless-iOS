import AppKit
import AVFoundation
import DesignSystem
import Foundation
import IrohaConnect
import Observation
import SolanaConnect
import WalletCore

/// The app's state: vault phase, wallets, the selected wallet's data,
/// navigation and sheets. Views read it; commands call it.
@MainActor
@Observable
public final class AppModel {
    public let services: WalletServices
    public let settings: AppSettings
    public let tonWebsites: TonWebsitesModel?
    public let iroha: IrohaConnectModel?
    public let connections: SolanaConnectModel?

    let portfolio: PortfolioStore
    let activity: ActivityStore
    /// Visible asset history follows the same refreshes as the wallet, including after a send.
    private(set) var refreshRevision = 0
    let securitySettings: SecuritySettingsModel
    let walletsSettings: WalletsSettingsModel
    let networkNodes: NodesModel
    let settingsNodes: NodesModel

    private(set) var vaultState: VaultState?
    private(set) var wallets: [Wallet] = []
    private(set) var walletsLoaded = false
    private(set) var walletsError: String?
    private(set) var polkaswap: PolkaswapModel?
    private(set) var selectedWalletID: WalletID? {
        didSet {
            guard oldValue != selectedWalletID else { return }
            copyRequest = nil
            explorerRequest = nil
            tonWebsites?.selectionChanged()
            polkaswap?.invalidate()
            polkaswap = selectedWallet.map { wallet in
                PolkaswapModel(wallet: wallet, services: services, onWhitelistUpdate: { [weak self] in
                    guard let self, self.selectedWalletID == wallet.id, self.isUnlocked else { return }
                    await self.portfolio.refreshIfCatalogChanged(wallet: wallet, fiat: self.settings.fiat,
                                                                 includeTestnets: self.settings.showTestnets)
                }) { [weak self] in
                    guard let self, self.selectedWalletID == wallet.id, self.isUnlocked else { return }
                    await self.refresh()
                }
            }
        }
    }
    private(set) var onboarding: OnboardingModel?
    private(set) var lockModel: LockModel
    private(set) var toast: Toast?

    var section: SidebarSection = .portfolio {
        didSet {
            if oldValue == .polkaswap, section != .polkaswap { polkaswap?.leaveReview() }
        }
    }
    var searchText = ""
    var sheet: SheetRoute? {
        // However a sheet goes (closed, locked away, or replaced because a
        // menu command opened another), what it held goes with it: typed
        // secrets, a revealed phrase, an approval that is still running.
        didSet {
            if sheet != nil, section == .polkaswap { polkaswap?.leaveReview() }
            guard let oldValue, oldValue.id != sheet?.id else { return }
            switch oldValue {
            case .send(let model): model.cancelObservation()
            case .addWallet(let model): model.wipeSecrets()
            case .backup(let model): model.finishSecretAction()
            case .receive: break
            }
        }
    }
    var selectedAssetID: AssetID?
    var selectedActivityID: String?
    var selectedNetworkID: ChainID?

    @ObservationIgnored private var autoLock: AutoLockController?
    @ObservationIgnored private var stateTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var started = false

    @ObservationIgnored private var walletLoad: UUID?

    // Copy and Explorer may run concurrently. A newer command of the same kind supersedes the old one.
    @ObservationIgnored private var copyRequest: UUID?
    @ObservationIgnored private var explorerRequest: UUID?
    @ObservationIgnored private let clipboard: Clipboard

    /// - Parameter clipboard: where "Copy Address" writes; the general
    ///   pasteboard unless a test supplies its own.
    public init(services: WalletServices, settings: AppSettings? = nil, clipboard: Clipboard? = nil,
                connections: SolanaConnectModel? = nil, iroha: IrohaConnectModel? = nil, tonWebsites: TonWebsitesModel? = nil) {
        self.iroha = iroha
        self.tonWebsites = tonWebsites
        self.connections = connections
        let settings = settings ?? AppSettings()
        self.services = services
        self.settings = settings
        self.clipboard = clipboard ?? .shared
        portfolio = PortfolioStore(services: services)
        activity = ActivityStore(services: services)
        securitySettings = SecuritySettingsModel(vault: services.vault)
        lockModel = LockModel(vault: services.vault)
        networkNodes = NodesModel(nodeService: services.nodes)
        settingsNodes = NodesModel(nodeService: services.nodes)
        // The wallets model reports changes back so lists stay current.
        let relay = ChangeRelay()
        walletsSettings = WalletsSettingsModel(services: services) { await relay.fire() }
        relay.action = { [weak self] in await self?.walletsChanged() }
    }

    // MARK: Lifecycle

    /// Starts following the vault and (optionally) the system events that
    /// lock the app. Safe to call more than once.
    public func start(monitorSystem: Bool = true) {
        guard !started else { return }
        started = true
        BrandFont.registerIfNeeded()
        applyAppearance()
        if monitorSystem {
            let controller = AutoLockController(
                policy: { [weak self] in
                    self?.settings.autoLockPolicy ?? AutoLockPolicy(idleMinutes: 5, lockOnSleep: true, lockOnScreenLock: true)
                },
                isUnlocked: { [weak self] in self?.vaultState == .unlocked },
                lock: { [weak self] in self?.lock() }
            )
            controller.start()
            autoLock = controller
        }
        let vault = services.vault
        stateTask = Task { [weak self] in
            for await state in vault.stateUpdates() {
                guard let self else { return }
                await self.handle(state)
            }
        }
    }

    var route: RootRoute {
        guard let vaultState else { return .launching }
        switch vaultState {
        case .uninitialized: return .onboarding
        case .locked: return .locked
        case .unlocked: return onboarding != nil ? .onboarding : .main
        }
    }

    var isUnlocked: Bool { vaultState == .unlocked }

    /// Reacts to a vault state change. Locking and erasing drop everything
    /// sensitive the interface holds.
    func handle(_ state: VaultState) async {
        let previous = vaultState
        vaultState = state
        if state != .unlocked { tonWebsites?.vaultChanged(state) }
        if let connections { Task { await connections.vaultChanged(state) } }
        if state != .unlocked { await iroha?.vaultChanged(state) }
        switch state {
        case .uninitialized:
            clearSensitiveState()
            // Nothing to forget at a first launch; after "Erase All Data" this
            // drops the hidden assets and the remembered wallet.
            settings.forgetWalletState()
            onboarding = makeOnboarding(.firstRun)
        case .locked:
            clearSensitiveState()
            onboarding = nil
            lockModel = LockModel(vault: services.vault)
            await lockModel.load()
        case .unlocked:
            guard previous != .unlocked else { return }
            autoLock?.noteActivity()
            if let onboarding, onboarding.mode == .firstRun {
                // The password was just set; the flow goes on to the first wallet.
                return
            }
            await loadWallets()
            if walletsLoaded, wallets.isEmpty {
                onboarding = makeOnboarding(.firstWallet)
            }
            await refresh()
        }
    }

    private func makeOnboarding(_ mode: OnboardingModel.Mode) -> OnboardingModel {
        OnboardingModel(mode: mode, services: services, existingWalletCount: wallets.count) { [weak self] wallet in
            self?.finishOnboarding(with: wallet)
        }
    }

    private func finishOnboarding(with wallet: Wallet) {
        onboarding = nil
        if case .addWallet = sheet { sheet = nil }
        Task {
            await loadWallets()
            await selectWallet(wallet.id)
        }
    }

    /// Forgets wallet data, typed secrets and open sheets.
    private func clearSensitiveState() {
        // Every lock path, including ones the vault starts: a copied phrase goes too.
        clipboard.clearConcealed()
        // Address codes are public, but nothing of the wallet stays drawn after a lock.
        QRCode.forgetDrawnCodes()
        onboarding?.wipeSecrets()
        sheet = nil
        portfolio.reset()
        activity.reset()
        walletsSettings.reset()
        securitySettings.clearSecrets()
        walletLoad = nil
        wallets = []
        walletsLoaded = false
        walletsError = nil
        selectedWalletID = nil
        selectedAssetID = nil
        selectedActivityID = nil
        searchText = ""
        toast = nil
    }

    // MARK: Wallets

    var selectedWallet: Wallet? {
        wallets.first { $0.id == selectedWalletID }
    }

    func loadWallets() async {
        guard isUnlocked else { return }
        // A lock or a newer retry retires this read, even if the app unlocks again.
        let request = UUID()
        walletLoad = request
        do {
            let loaded = try await services.wallets.wallets()
            guard isUnlocked, walletLoad == request else { return }
            iroha?.walletsChanged(Set(loaded.map(\.id)))
            wallets = loaded
            walletsLoaded = true
            walletsError = nil
            if selectedWallet == nil {
                let remembered = loaded.first { $0.id.description == settings.selectedWalletID }
                selectedWalletID = (remembered ?? loaded.first)?.id
            }
            // Setup unlocks the vault before it creates the first wallet. Keep a cold-launch
            // link queued until an account can be chosen in the main interface.
            let websiteState: VaultState = loaded.isEmpty || onboarding != nil ? .locked : .unlocked
            tonWebsites?.walletsChanged(Set(loaded.filter(\.hasRecoveryPhrase).map(\.id)))
            tonWebsites?.vaultChanged(websiteState)
            await iroha?.vaultChanged(websiteState)
        } catch {
            guard isUnlocked, walletLoad == request else { return }
            walletsError = ErrorText.message(for: error)
        }
    }

    func selectWallet(_ id: WalletID) async {
        guard wallets.contains(where: { $0.id == id }) else { return }
        if id != selectedWalletID {
            selectedWalletID = id
            selectedAssetID = nil
            selectedActivityID = nil
            portfolio.reset()
            activity.reset()
        }
        settings.selectedWalletID = id.description
        await refresh()
    }

    /// Selects the wallet at a one-based position (⌘1…⌘9).
    func selectWallet(at position: Int) async {
        guard wallets.indices.contains(position - 1) else { return }
        await selectWallet(wallets[position - 1].id)
    }

    /// Wallets were renamed, deleted or backed up in Settings.
    private func walletsChanged() async {
        let before = selectedWalletID
        await loadWallets()
        await connections?.reconcileAccounts()
        if selectedWallet == nil {
            selectedWalletID = wallets.first?.id
        }
        if wallets.isEmpty, walletsLoaded, isUnlocked {
            portfolio.reset()
            activity.reset()
            onboarding = makeOnboarding(.firstWallet)
        } else if before != selectedWalletID {
            portfolio.reset()
            activity.reset()
            await refresh()
        }
    }

    /// True when the wallet's phrase has not been confirmed as written down.
    func needsBackup(_ wallet: Wallet) -> Bool {
        wallet.hasRecoveryPhrase && !wallet.isBackedUp
    }

    var walletsNeedingBackup: Int {
        wallets.filter(needsBackup).count
    }

    // MARK: Data

    /// Reloads balances, prices and history of the selected wallet.
    func refresh() async {
        guard isUnlocked, let wallet = selectedWallet else { return }
        refreshRevision += 1
        let fiat = settings.fiat
        let testnets = settings.showTestnets
        let portfolio = portfolio
        let activity = activity
        async let balances: Void = portfolio.refresh(wallet: wallet, fiat: fiat, includeTestnets: testnets)
        async let history: Void = activity.refresh(wallet: wallet)
        _ = await (balances, history)
        if case .send(let model) = sheet {
            model.updateRows(sendableRows(for: wallet))
        }
    }

    var assetFilter: AssetFilter {
        AssetFilter(
            hideZeroBalances: settings.hideZeroBalances,
            showTestnets: settings.showTestnets,
            hiddenAssetKeys: settings.hiddenAssetKeys,
            search: ""
        )
    }

    /// Rows that count towards totals and charts: no testnets, no hidden assets.
    var portfolioRows: [AssetRow] {
        var filter = assetFilter
        filter.hideZeroBalances = false
        return filter.apply(to: portfolio.rows(for: selectedWallet))
    }

    var summary: PortfolioSummary {
        PortfolioSummary(rows: portfolioRows)
    }

    /// Total value as shown in the toolbar and the menu bar: masked in
    /// privacy mode, a dash until prices arrive.
    var totalValueText: String {
        guard isUnlocked, selectedWallet != nil else { return "—" }
        if settings.balancesHidden { return Money.mask }
        let summary = summary
        guard summary.pricedRowCount > 0 else { return "—" }
        return Money.fiat(summary.total, currency: settings.fiat)
    }

    private func sendableRows(for wallet: Wallet) -> [AssetRow] {
        var filter = assetFilter
        filter.hideZeroBalances = false
        return filter.apply(to: portfolio.rows(for: wallet)).filter { !$0.id.isPortfolioOnly }
    }

    // MARK: Actions

    func lock() {
        guard isUnlocked else { return }
        clearSensitiveState()
        let vault = services.vault
        Task { await vault.lock() }
    }

    func toggleBalancesHidden() {
        settings.balancesHidden.toggle()
    }

    static let sendSound: AVAudioPlayer? = {
        guard let url = DesignSystemResources.url(
            forResource: "feedback-send", withExtension: "m4a", subdirectory: "Brand/Audio"
        ) else { return nil }
        return try? AVAudioPlayer(contentsOf: url)
    }()

    func presentSend(assetID: AssetID? = nil) {
        guard isUnlocked, let wallet = selectedWallet else { return }
        guard !wallet.isWatchOnly else {
            showToast("Watch-only wallets cannot send.", symbol: "eye")
            return
        }
        let rows = sendableRows(for: wallet)
        guard !rows.isEmpty else {
            showToast("Balances are still loading.", symbol: "hourglass")
            return
        }
        let preferred = assetID ?? (section == .assets ? selectedAssetID : nil)
        if preferred?.isPortfolioOnly == true {
            showToast("This asset supports balances and activity only.", symbol: "info.circle")
            return
        }
        sheet = .send(SendModel(
            wallet: wallet, rows: rows, initialAssetID: preferred, fiat: settings.fiat, services: services,
            onSent: { [weak self] in
                guard let self, isUnlocked, settings.soundEffectsEnabled, NSApplication.shared.isActive,
                      let player = Self.sendSound else { return }
                player.currentTime = 0
                player.play()
            },
            onCompleted: { [weak self] in
                Task { await self?.refresh() }
            }
        ))
    }

    func presentReceive(chainID: ChainID? = nil) {
        guard isUnlocked, let wallet = selectedWallet else { return }
        let chains = portfolio.chains(for: wallet, includeTestnets: settings.showTestnets)
        guard !chains.isEmpty else {
            showToast("Networks are still loading.", symbol: "hourglass")
            return
        }
        let preferred = chainID ?? (section == .assets ? selectedAssetID?.chainID : nil)
        if let preferred, AssetID.native(preferred).isPortfolioOnly {
            showToast("This network supports balances and activity only.", symbol: "info.circle")
            return
        }
        sheet = .receive(ReceiveModel(wallet: wallet, chains: chains, assets: portfolio.catalogAssets, initialChainID: preferred, services: services))
    }

    /// "New Wallet" goes straight to a new phrase; "Import Wallet" shows the ways to import.
    func presentAddWallet(creating: Bool) {
        guard isUnlocked, onboarding == nil else { return }
        let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: wallets.count) { [weak self] wallet in
            self?.finishOnboarding(with: wallet)
        }
        sheet = .addWallet(model)
        if creating {
            Task { await model.choose(.create) }
        }
    }

    /// A `.json` backup was dropped on the main window: open Add Wallet on
    /// the JSON step with the file loaded.
    func importJSON(from url: URL) {
        guard isUnlocked, onboarding == nil else { return }
        if sheet == nil { presentAddWallet(creating: false) }
        guard case .addWallet(let model) = sheet else { return }
        Task {
            if model.step == .welcome { await model.choose(.importJSON) }
            if model.step == .importJSON { model.loadJSON(from: url) }
        }
    }

    func presentBackup(for wallet: Wallet) {
        guard isUnlocked else { return }
        walletsSettings.begin(.revealPhrase(wallet))
        sheet = .backup(walletsSettings)
    }

    func dismissSheet() {
        sheet = nil
    }

    /// Copies the selected wallet's address: the selected asset's network in
    /// Assets, otherwise its first network.
    func copyAddress() async {
        guard isUnlocked, let wallet = selectedWallet else { return }
        let chains = portfolio.chains(for: wallet, includeTestnets: settings.showTestnets)
        let chain = chains.first { $0.id == selectedAssetID?.chainID && section == .assets } ?? chains.first
        guard let chain else { return }
        await copyAddress(on: chain)
    }

    func copyAddress(on chain: Chain) async {
        guard isUnlocked, let wallet = selectedWallet else { return }
        let request = UUID()
        copyRequest = request
        do {
            let address = try await services.wallets.receiveAddress(of: wallet.id, on: chain.id)
            guard isUnlocked, copyRequest == request, !Task.isCancelled else { return }
            guard case .loaded = ReceiveModel.AddressState.resolve(address, on: chain.id) else {
                showToast("Nexus account is view only. Do not deposit funds.", symbol: "exclamationmark.triangle")
                return
            }
            clipboard.copy(address)
            showToast("\(chain.name) address copied", symbol: "doc.on.doc")
        } catch {
            guard isUnlocked, copyRequest == request, !Task.isCancelled else { return }
            showToast(ErrorText.message(for: error), symbol: "exclamationmark.triangle")
        }
    }

    /// Opens the wallet's account page on a network's block explorer.
    func showAccountInExplorer(on chain: Chain) async {
        guard isUnlocked, let wallet = selectedWallet else { return }
        let request = UUID()
        explorerRequest = request
        do {
            let address = try await services.wallets.address(of: wallet.id, on: chain.id)
            guard isUnlocked, explorerRequest == request, !Task.isCancelled else { return }
            guard case .loaded = ReceiveModel.AddressState.resolve(address, on: chain.id) else {
                showToast("Nexus account is view only. Do not deposit funds.", symbol: "exclamationmark.triangle")
                return
            }
            openExplorer(chain.explorer?.accountURL(address: address))
        } catch {
            guard isUnlocked, explorerRequest == request, !Task.isCancelled else { return }
            showToast(ErrorText.message(for: error), symbol: "exclamationmark.triangle")
        }
    }

    func hideAsset(_ id: AssetID) {
        settings.setHidden(true, assetID: id)
        if selectedAssetID == id { selectedAssetID = nil }
        showToast("Asset hidden. Show it again in Settings.", symbol: "eye.slash")
    }

    func openExplorer(_ url: URL?) {
        guard let url = AddressFormat.webURL(url) else { return }
        NSWorkspace.shared.open(url)
    }

    func showToast(_ text: String, symbol: String) {
        toastTask?.cancel()
        let toast = Toast(text: text, symbol: symbol)
        self.toast = toast
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, self?.toast == toast else { return }
            self?.toast = nil
        }
    }

    /// Applies the appearance chosen in Settings to every window of the app.
    func applyAppearance() {
        NSApplication.shared.appearance = settings.appearance.nsAppearance
    }

    /// The user did something; restarts the idle timer.
    func noteActivity() {
        autoLock?.noteActivity()
    }
}

/// Lets a child model call back into the app model that owns it.
@MainActor
private final class ChangeRelay {
    var action: (() async -> Void)?

    func fire() async {
        await action?()
    }
}
