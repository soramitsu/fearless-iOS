import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// One element of a rendered view's accessibility tree.
@MainActor
struct CovM1Node {
    let role: String
    let label: String
    let value: String
    let title: String
    let help: String
    let enabled: Bool
    let object: NSObject

    /// Everything the element says, for text searches.
    var text: String { [label, value, title, help].filter { !$0.isEmpty }.joined(separator: " | ") }

    var isButtonLike: Bool {
        role == NSAccessibility.Role.button.rawValue
            || role == NSAccessibility.Role.checkBox.rawValue
            || role == NSAccessibility.Role.radioButton.rawValue
            || role == NSAccessibility.Role.menuButton.rawValue
            || role == NSAccessibility.Role.popUpButton.rawValue
            || role == NSAccessibility.Role.link.rawValue
    }

    /// Presses the element as VoiceOver would.
    @discardableResult
    func press() -> Bool {
        // SwiftUI's elements implement the method without a Swift-visible
        // protocol conformance, so it is called through its implementation.
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        let press = unsafeBitCast(object.method(for: selector), to: Press.self)
        return press(object, selector)
    }
}

/// A SwiftUI view hosted in a window that is never shown. The window sits far
/// outside every display and is never ordered in, so nothing reaches the screen.
@MainActor
final class CovM1Window {
    let window: NSWindow
    let host: NSHostingView<AnyView>

    init(_ view: some View, size: CGSize = CGSize(width: 1280, height: 820), bridgesScene: Bool = false) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: AnyView(view.environment(\.staticRendering, true)))
        host.sizingOptions = []
        if bridgesScene {
            // Toolbar items, the title and the search field go to the window.
            host.sceneBridgingOptions = [.all]
        }
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
    }

    /// Lets SwiftUI update and queued main-actor work run.
    func pump(_ seconds: TimeInterval = 0.03) async {
        spin()
        try? await Task.sleep(for: .seconds(seconds))
        spin()
    }

    /// Lays the view out and lets the run loop turn once.
    func spin() {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        host.layoutSubtreeIfNeeded()
    }

    /// Pumps until the condition holds or the time is up. The default is the
    /// bound `waitUntil` uses, for the same busy machines.
    func settle(timeout: TimeInterval = 20, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            await pump()
        }
        return true
    }

    /// Pumps until some element says `text`.
    @discardableResult
    func waitFor(_ text: String, timeout: TimeInterval = 20) async -> Bool {
        await settle(timeout: timeout) { self.contains(text) }
    }

    func nodes() -> [CovM1Node] {
        CovM1AX.withTree { CovM1AX.nodes(in: host) }
    }

    /// The accessibility tree plus the rows of every table, which AppKit
    /// keeps out of the tree until an assistive client scrolls to them.
    func snapshot() -> CovM1Snapshot {
        CovM1AX.withTree {
            var all = CovM1AX.nodes(in: host)
            for table in CovM1AX.tables(in: host) {
                let visible = table.rows(in: table.visibleRect)
                for row in visible.location..<(visible.location + visible.length) {
                    if let rowView = table.rowView(atRow: row, makeIfNecessary: false) {
                        all += CovM1AX.nodes(in: rowView)
                    }
                }
            }
            return CovM1Snapshot(nodes: all)
        }
    }

    /// The whole window's tree: the content plus the toolbar and title bar.
    func windowSnapshot() -> CovM1Snapshot {
        CovM1AX.withTree { CovM1Snapshot(nodes: CovM1AX.nodes(in: window)) }
    }

    /// The toolbar's search field, when the content put one there.
    var searchField: NSSearchField? {
        window.toolbar?.items.compactMap { ($0 as? NSSearchToolbarItem)?.searchField }.first
    }

    /// Rows the tables of the window hold.
    var tableRowCounts: [Int] {
        CovM1AX.tables(in: host).map(\.numberOfRows)
    }

    /// Every label, value, title and help text, one entry per element.
    func texts() -> [String] {
        nodes().map(\.text).filter { !$0.isEmpty }
    }

    func contains(_ text: String) -> Bool {
        nodes().contains { $0.text.contains(text) }
    }

    func count(_ text: String) -> Int {
        nodes().filter { $0.text.contains(text) }.count
    }

    /// The first button-like element whose label or title is `label`.
    func button(_ label: String) -> CovM1Node? {
        let candidates = nodes().filter(\.isButtonLike)
        return candidates.first { $0.label == label || $0.title == label }
            ?? candidates.first { $0.label.hasPrefix(label) || $0.title.hasPrefix(label) }
    }

    /// Presses the button named `label`; false when it is missing or the press was refused.
    @discardableResult
    func press(_ label: String) async -> Bool {
        // A segment of a segmented picker is selected on its control: an
        // accessibility press on it starts AppKit click tracking whose late
        // run-loop stop once ended the test process between tests.
        if selectSegment(label) {
            await pump()
            return true
        }
        let result: Bool? = CovM1AX.withTree {
            let candidates = CovM1AX.nodes(in: host).filter(\.isButtonLike)
            guard let button = candidates.first(where: { $0.label == label || $0.title == label })
                ?? candidates.first(where: { $0.label.hasPrefix(label) || $0.title.hasPrefix(label) }) else { return nil }
            return button.press()
        }
        await pump()
        return result ?? false
    }

    /// Selects the segment titled `label` and sends the control's action, as a click does.
    func selectSegment(_ label: String) -> Bool {
        for control in CovM1AX.segmentedControls(in: host) {
            for index in 0..<control.segmentCount where control.label(forSegment: index) == label {
                control.selectedSegment = index
                control.sendAction(control.action, to: control.target)
                return true
            }
        }
        return false
    }

    /// The context menu a table builds for one of its rows, as a secondary
    /// click on the row asks for it. The menu is built, never shown.
    func contextMenu(forRow row: Int, in table: NSTableView) -> NSMenu? {
        let rect = table.rect(ofRow: row)
        let point = table.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return nil }
        return table.menu(for: event)
    }

    /// Chooses the enabled item titled `title`, as a click on it does.
    @discardableResult
    func choose(_ title: String, in menu: NSMenu) async -> Bool {
        let index = menu.indexOfItem(withTitle: title)
        guard index >= 0, menu.item(at: index)?.isEnabled == true else { return false }
        menu.performActionForItem(at: index)
        await pump()
        return true
    }

    /// Windows of finished tests. They are kept, emptied, for the rest of the
    /// run: accessibility work that AppKit queued for their elements must
    /// never meet a freed view graph.
    private static var retired: [NSWindow] = []

    func close() {
        window.makeFirstResponder(nil)
        host.rootView = AnyView(EmptyView())
        spin()
        window.orderOut(nil)
        Self.retired.append(window)
    }
}

@MainActor
enum CovM1AX {
    /// SwiftUI builds its accessibility elements only while an assistive
    /// client is attached; these in-process attributes on the test's own
    /// application object are what such a client sets. They are set before
    /// every read and left on. The other lanes' suites run beside M1's in the
    /// same process and set them once, so switching them off after a read
    /// emptied those suites' trees. (The run-loop stop that once ended the
    /// test process came from accessibility presses on segmented-picker
    /// segments, which `selectSegment` avoids, not from these attributes.)
    static func withTree<T>(_ body: () -> T) -> T {
        enableTree()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        return body()
    }

    private static func enableTree() {
        // The attribute setter is the old informal protocol; called by name to keep the build free of deprecation warnings.
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        for attribute in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
            _ = NSApplication.shared.perform(selector, with: NSNumber(value: true), with: attribute as NSString)
        }
    }

    /// Reads an accessibility getter through Key-Value Coding, only when the
    /// element implements it (a missing key would raise).
    static func read(_ object: NSObject, _ key: String, getter: String? = nil) -> Any? {
        guard object.responds(to: NSSelectorFromString(getter ?? key)) else { return nil }
        return object.value(forKey: key)
    }

    static func children(of object: NSObject) -> [Any] {
        // The text view behind `.textSelection(.enabled)` recurses without end
        // when its children are asked for their labels (found by lane M2).
        if isDressedPlatformView(object) { return [] }
        if let view = object as? NSView { return view.accessibilityChildren() ?? [] }
        return read(object, "accessibilityChildren") as? [Any] ?? []
    }

    static func string(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let attributed as NSAttributedString: return attributed.string
        case let number as NSNumber: return number.stringValue
        case nil: return ""
        case let other?: return "\(other)"
        }
    }

    /// The element's value; values set with `.accessibilityValue` on custom
    /// elements only come back as the value description.
    static func value(of object: NSObject) -> String {
        let value = string(read(object, "accessibilityValue"))
        return value.isEmpty ? string(read(object, "accessibilityValueDescription")) : value
    }

    /// AppKit views that SwiftUI dresses with its own accessibility values.
    /// Asking them for a label sends SwiftUI back to the view for its role,
    /// and the two recurse until the stack overflows; they are listed by role only.
    static func isDressedPlatformView(_ object: NSObject) -> Bool {
        object is NSProgressIndicator || NSStringFromClass(type(of: object)).contains("TextInteraction")
    }

    static func node(_ object: NSObject) -> CovM1Node? {
        guard object.responds(to: NSSelectorFromString("accessibilityRole")) else { return nil }
        if isDressedPlatformView(object) {
            return CovM1Node(role: string(read(object, "accessibilityRole")), label: "", value: "", title: "", help: "", enabled: true, object: object)
        }
        return CovM1Node(
            role: string(read(object, "accessibilityRole")),
            label: string(read(object, "accessibilityLabel")),
            value: value(of: object),
            title: string(read(object, "accessibilityTitle")),
            help: string(read(object, "accessibilityHelp")),
            enabled: (read(object, "accessibilityEnabled", getter: "isAccessibilityEnabled") as? Bool) ?? true,
            object: object
        )
    }

    static func segmentedControls(in view: NSView) -> [NSSegmentedControl] {
        var result: [NSSegmentedControl] = []
        if let control = view as? NSSegmentedControl { result.append(control) }
        for subview in view.subviews { result += segmentedControls(in: subview) }
        return result
    }

    static func tables(in view: NSView) -> [NSTableView] {
        var result: [NSTableView] = []
        if let table = view as? NSTableView { result.append(table) }
        for subview in view.subviews { result += tables(in: subview) }
        return result
    }

    static func nodes(in root: NSObject) -> [CovM1Node] {
        var result: [CovM1Node] = []
        var stack: [NSObject] = [root]
        var seen: Set<ObjectIdentifier> = []
        while let object = stack.popLast(), result.count < 20_000 {
            guard seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if let node = node(object) { result.append(node) }
            for child in children(of: object).reversed() {
                if let child = child as? NSObject { stack.append(child) }
            }
        }
        return result
    }
}

/// Builders shared by the M1 tests.
@MainActor
enum CovM1Make {
    static let inputs = GalleryHost.Inputs(
        password: PreviewWalletServices.samplePassword,
        recipient: PreviewSampleData.sampleRecipientPolkadot,
        wrongNetworkRecipient: PreviewSampleData.sampleRecipientKusama,
        importWords: PreviewWalletServices.samplePhrase(.words12)
    )

    /// A pasteboard of the test's own, so nothing reaches the user's clipboard.
    static func clipboard() -> (Clipboard, NSPasteboard) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("fearless.covm1.\(UUID().uuidString)"))
        return (Clipboard(pasteboard: pasteboard), pasteboard)
    }

    /// An app model over the services, started and settled on the main
    /// window with balances and activity loaded.
    static func unlockedApp(
        _ scenario: PreviewScenario = .standard,
        services: WalletServices? = nil,
        settings: AppSettings? = nil,
        wallet: WalletID? = nil
    ) async throws -> (AppModel, NSPasteboard) {
        let (clipboard, pasteboard) = clipboard()
        let app = AppModel(
            services: services ?? PreviewWalletServices.make(scenario: scenario.instant()),
            settings: settings ?? makeSettings(),
            clipboard: clipboard
        )
        app.start(monitorSystem: false)
        try #require(await waitUntil { app.route == .main && app.selectedWallet != nil })
        if let wallet, wallet != app.selectedWalletID {
            await app.selectWallet(wallet)
        }
        try #require(await waitUntil { app.portfolio.lastUpdated != nil && app.activity.state != .loading && app.activity.state != .idle })
        return (app, pasteboard)
    }

    /// Prepares a gallery screen over a fresh preview scenario.
    static func gallery(_ screen: GalleryScreen, scenario: PreviewScenario, configure: (AppSettings) -> Void = { _ in }) async throws -> GalleryHost {
        let settings = makeSettings()
        configure(settings)
        let host = GalleryHost(screen: screen, services: PreviewWalletServices.make(scenario: scenario.instant()), settings: settings, inputs: inputs)
        try #require(await host.prepare(timeout: .seconds(60)), "\(screen.rawValue) did not reach its state")
        return host
    }
}

/// What a rendered view showed at one moment.
@MainActor
struct CovM1Snapshot {
    let nodes: [CovM1Node]

    /// True when some element's label, value, title or help contains `text`.
    func has(_ text: String) -> Bool {
        nodes.contains { $0.text.contains(text) }
    }

    func node(_ text: String) -> CovM1Node? {
        nodes.first { $0.text.contains(text) }
    }

    func count(_ text: String) -> Int {
        nodes.filter { $0.text.contains(text) }.count
    }

    /// The first element whose label is exactly `label`.
    func labeled(_ label: String) -> CovM1Node? {
        nodes.first { $0.label == label }
    }

    /// The first button-like element whose label or title is `label` (or starts with it).
    func button(_ label: String) -> CovM1Node? {
        let candidates = nodes.filter(\.isButtonLike)
        return candidates.first { $0.label == label || $0.title == label }
            ?? candidates.first { $0.label.hasPrefix(label) || $0.title.hasPrefix(label) }
    }

    var description: String {
        nodes.map { "\($0.role) [\($0.label)] [\($0.value)] [\($0.title)]" }.joined(separator: "\n")
    }
}

/// Every M1 suite runs inside this one, one test at a time: they share the
/// main actor and render windows, and interleaving them slowed each down
/// past its timeouts.
@MainActor
@Suite("CovM1", .serialized)
struct CovM1Tests {}

/// A gate that holds service calls until the test opens it, for loading states.
actor CovM1Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

/// Wallet service that can fail or hold the calls the views make, and
/// forwards everything else to the preview service.
struct CovM1Wallets: WalletServicing {
    let base: any WalletServicing
    var failWallets: WalletError?
    var failAddress: WalletError?
    var addressGate: CovM1Gate?
    var heldAddressChain: ChainID?
    var onAddressRequest: (@MainActor @Sendable () -> Void)?
    var walletsGate: CovM1Gate?
    var paymentAddress: String?

    func wallets() async throws -> [Wallet] {
        if let walletsGate { await walletsGate.wait() }
        if let failWallets { throw failWallets }
        return try await base.wallets()
    }
    var mnemonicWordList: [String] { base.mnemonicWordList }
    func generateMnemonic(length: MnemonicLength) async throws -> [String] { try await base.generateMnemonic(length: length) }
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation { await base.validateMnemonic(words) }
    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview { try await base.previewAddresses(for: source) }
    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet { try await base.addWallet(name: name, source: source) }
    func renameWallet(_ id: WalletID, to name: String) async throws { try await base.renameWallet(id, to: name) }
    func deleteWallet(_ id: WalletID) async throws { try await base.deleteWallet(id) }
    func markBackedUp(_ id: WalletID) async throws { try await base.markBackedUp(id) }
    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup { try await base.exportMnemonic(id, approval: approval) }
    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data {
        try await base.exportJSON(id, ecosystem: ecosystem, approval: approval, exportPassword: exportPassword)
    }
    func address(of id: WalletID, on chainID: ChainID) async throws -> String {
        if let addressGate, heldAddressChain == nil || heldAddressChain == chainID {
            await onAddressRequest?()
            await addressGate.wait()
        }
        if let failAddress { throw failAddress }
        return try await base.address(of: id, on: chainID)
    }
    func receiveAddress(of id: WalletID, on chainID: ChainID) async throws -> String {
        if let paymentAddress { return paymentAddress }
        return try await address(of: id, on: chainID)
    }
}

/// Balance service that holds some networks, drops some answers or fails some.
struct CovM1Balances: BalanceServicing {
    let base: any BalanceServicing
    var gate: CovM1Gate?
    var heldChains: Set<ChainID> = []
    var droppedAssets: Set<AssetID> = []

    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>] {
        if let gate, assets.contains(where: { heldChains.contains($0.chainID) }) { await gate.wait() }
        var results = await base.balances(of: walletID, assets: assets)
        for asset in droppedAssets { results[asset] = nil }
        return results
    }
}

/// Price service that fails, holds, or turns every change negative.
struct CovM1Prices: PriceServicing {
    let base: any PriceServicing
    var fail: WalletError?
    var negateChanges = false
    var extra: [String: Decimal] = [:]

    func prices(for priceIDs: Set<String>, in currency: FiatCurrency) async throws -> [String: AssetPrice] {
        if let fail { throw fail }
        var prices = try await base.prices(for: priceIDs, in: currency)
        if negateChanges {
            for (id, price) in prices {
                prices[id] = AssetPrice(priceID: id, currency: price.currency, value: price.value, change24h: -abs(price.change24h ?? 1) - 1)
            }
        }
        for (id, value) in extra where priceIDs.contains(id) {
            prices[id] = AssetPrice(priceID: id, currency: currency, value: value, change24h: 1)
        }
        return prices
    }
}

/// History that fails, waits, or is replaced. A replacement is the whole
/// history: it is the newest page, and nothing is older.
struct CovM1Activity: ActivityServicing {
    let base: any ActivityServicing
    var fail: WalletError?
    var gate: CovM1Gate?
    var page: ActivityPage?

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        if let gate { await gate.wait() }
        if let fail { throw fail }
        if let page { return cursor == nil ? page : ActivityPage(items: []) }
        return try await base.activity(of: walletID, assets: assets, before: cursor, limit: limit)
    }
}

/// Catalog that can hold its answer or give assets other price feeds.
struct CovM1Catalog: ChainCatalogServicing {
    let base: any ChainCatalogServicing
    var gate: CovM1Gate?
    var priceIDs: [AssetID: String] = [:]

    func chains() async -> [Chain] {
        if let gate { await gate.wait() }
        return await base.chains()
    }

    func assets() async -> [Asset] {
        if let gate { await gate.wait() }
        return await base.assets().map { asset in
            var copy = asset
            if let priceID = priceIDs[asset.id] { copy.priceID = priceID }
            return copy
        }
    }
}

extension CovM1Make {
    /// Preview services with some of them replaced.
    static func services(
        _ scenario: PreviewScenario = .standard,
        wallets: ((any WalletServicing) -> any WalletServicing)? = nil,
        balances: ((any BalanceServicing) -> any BalanceServicing)? = nil,
        prices: ((any PriceServicing) -> any PriceServicing)? = nil,
        activity: ((any ActivityServicing) -> any ActivityServicing)? = nil,
        catalog: ((any ChainCatalogServicing) -> any ChainCatalogServicing)? = nil
    ) -> WalletServices {
        let base = PreviewWalletServices.make(scenario: scenario.instant())
        return WalletServices(
            vault: base.vault,
            wallets: wallets?(base.wallets) ?? base.wallets,
            catalog: catalog?(base.catalog) ?? base.catalog,
            nodes: base.nodes,
            balances: balances?(base.balances) ?? base.balances,
            prices: prices?(base.prices) ?? base.prices,
            transfers: base.transfers,
            activity: activity?(base.activity) ?? base.activity
        )
    }

    /// An app model that has started and reached the main window, without
    /// waiting for balances (for loading states).
    static func startedApp(services: WalletServices, settings: AppSettings? = nil) async throws -> (AppModel, NSPasteboard) {
        let (clipboard, pasteboard) = clipboard()
        let app = AppModel(services: services, settings: settings ?? makeSettings(), clipboard: clipboard)
        app.start(monitorSystem: false)
        try #require(await waitUntil { app.route == .main && app.selectedWallet != nil })
        return (app, pasteboard)
    }
}
