import AppKit
import Foundation
import Observation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Every lane M2 suite is nested here, so they run one at a time: each
/// renders windows and drives app models on the main actor, and running
/// them side by side only makes their waits time out on a loaded host.
@MainActor
@Suite(.serialized) struct CovM2 {}

/// One node of a rendered view's accessibility tree.
@MainActor
struct CovM2Element {
    let object: NSObject
    let role: String
    let label: String
    let title: String
    let value: String
    let enabled: Bool

    /// Every text the node exposes, for matching.
    var texts: [String] { [label, title, value].filter { !$0.isEmpty } }

    /// Anything that acts when pressed: buttons, links, menus, pop-ups, checkboxes.
    var isButton: Bool { Self.pressableRoles.contains(role) }

    static let pressableRoles: Set<String> = [
        NSAccessibility.Role.button.rawValue,
        NSAccessibility.Role.link.rawValue,
        NSAccessibility.Role.menuButton.rawValue,
        NSAccessibility.Role.popUpButton.rawValue,
        NSAccessibility.Role.checkBox.rawValue,
        NSAccessibility.Role.radioButton.rawValue,
        NSAccessibility.Role.disclosureTriangle.rawValue
    ]

    func matches(_ text: String) -> Bool { texts.contains { $0 == text } }
    func contains(_ text: String) -> Bool { texts.contains { $0.contains(text) } }

    /// Presses the control, as VoiceOver or a click would.
    @discardableResult
    func press() -> Bool {
        // AppKit-backed controls are driven through AppKit: an accessibility press on
        // a segment starts click tracking that can later stop the main run loop and
        // end the test process silently.
        if let control = Self.segmentedControl(for: object) {
            guard let index = (0..<control.segmentCount).first(where: { control.label(forSegment: $0) == label }) else { return false }
            control.selectedSegment = index
            return control.sendAction(control.action, to: control.target)
        }
        if let button = (object as? NSButton) ?? ((object as? NSCell)?.controlView as? NSButton) {
            button.performClick(nil)
            return true
        }
        if let node = object as? NSAccessibilityProtocol { return node.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        let press = unsafeBitCast(object.method(for: selector), to: Press.self)
        return press(object, selector)
    }
}

extension CovM2Element {
    /// The segmented control a segment element belongs to, if it is one.
    static func segmentedControl(for object: NSObject) -> NSSegmentedControl? {
        guard String(describing: type(of: object)).contains("Segment"),
              object.responds(to: NSSelectorFromString("accessibilityParent")),
              let parent = object.value(forKey: "accessibilityParent") as? NSObject else { return nil }
        return (parent as? NSSegmentedControl) ?? ((parent as? NSCell)?.controlView as? NSSegmentedControl)
    }
}

/// Test failures print only counts, never what a node says: some
/// screens show recovery phrases.
extension CovM2Element: CustomStringConvertible {
    nonisolated var description: String { "CovM2Element(redacted)" }
}

/// A flattened accessibility tree.
@MainActor
struct CovM2Tree: CustomStringConvertible {
    let elements: [CovM2Element]

    init(root: NSView) {
        var collected: [CovM2Element] = []
        var visited = Set<ObjectIdentifier>()
        Self.collect(root.accessibilityChildren() ?? [], into: &collected, visited: &visited, depth: 0)
        elements = collected
    }

    /// The trees under several nodes (table rows, which AppKit keeps out of
    /// the window's tree offscreen), the nodes included.
    init(roots: [NSObject]) {
        var collected: [CovM2Element] = []
        var visited = Set<ObjectIdentifier>()
        Self.collect(roots, into: &collected, visited: &visited, depth: 0)
        elements = collected
    }

    private static func collect(_ children: [Any], into result: inout [CovM2Element], visited: inout Set<ObjectIdentifier>, depth: Int) {
        guard depth < 80 else { return }
        for child in children {
            guard let object = child as? NSObject else { continue }
            guard visited.insert(ObjectIdentifier(object)).inserted else { continue }
            if object.responds(to: NSSelectorFromString("accessibilityRole")) {
                if trace {
                    print("COVM2TRACE \(depth) \(type(of: object)) role=\(text(read(object, "accessibilityRole")))")
                    fflush(stdout)
                }
                result.append(CovM2Element(
                    object: object,
                    role: text(read(object, "accessibilityRole")),
                    label: text(read(object, "accessibilityLabel")),
                    title: text(read(object, "accessibilityTitle")),
                    // Custom elements (`.accessibilityElement` + `.accessibilityValue`)
                    // expose their value only as the value description.
                    value: { let value = text(read(object, "accessibilityValue")); return value.isEmpty ? text(read(object, "accessibilityValueDescription")) : value }(),
                    enabled: (read(object, "accessibilityEnabled", getter: "isAccessibilityEnabled") as? Bool) ?? true
                ))
            }
            let next: [Any]
            if let view = object as? NSView {
                // The node under a selectable text's interaction view resolves
                // its role through that view and back again until the stack
                // overflows; the view itself already exposes the text.
                guard !String(describing: type(of: view)).contains("TextInteraction") else { continue }
                next = view.accessibilityChildren() ?? []
            } else {
                next = read(object, "accessibilityChildren") as? [Any] ?? []
            }
            collect(next, into: &result, visited: &visited, depth: depth + 1)
        }
    }

    /// Set COVM2_TRACE=1 to print each node's class and role (never its text)
    /// before it is read, to find a node that crashes the reader.
    private static let trace = ProcessInfo.processInfo.environment["COVM2_TRACE"] == "1"

    /// Reads an accessibility getter through Key-Value Coding, only when the
    /// node implements it (SwiftUI's nodes do not bridge to the protocol type).
    private static func read(_ object: NSObject, _ key: String, getter: String? = nil) -> Any? {
        guard object.responds(to: NSSelectorFromString(getter ?? key)) else { return nil }
        return object.value(forKey: key)
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let attributed as NSAttributedString: return attributed.string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    var allTexts: [String] { elements.flatMap(\.texts) }

    /// True when some node exposes exactly this text.
    func has(_ text: String) -> Bool { elements.contains { $0.matches(text) } }
    /// True when some node's text contains this fragment.
    func hasFragment(_ text: String) -> Bool { elements.contains { $0.contains(text) } }

    func button(_ text: String) -> CovM2Element? {
        elements.first { $0.isButton && $0.matches(text) } ?? elements.first { $0.isButton && $0.contains(text) }
    }

    var buttons: [CovM2Element] { elements.filter(\.isButton) }
    var buttonTitles: [String] { buttons.map { $0.label.isEmpty ? $0.title : $0.label } }

    func elements(role: NSAccessibility.Role) -> [CovM2Element] {
        elements.filter { $0.role == role.rawValue }
    }

    nonisolated var description: String { "CovM2Tree(redacted)" }
}

/// Hosts a SwiftUI view in a window that is never shown (it sits far
/// outside every display and is never ordered front).
/// A window that remembers every sharing type it was given. On this macOS
/// an offscreen window keeps reporting `.none` once it was set, so the
/// value the code last asked for is what the getter returns.
final class CovM2Window: NSWindow {
    private(set) var sharingTypeSets: [NSWindow.SharingType] = []

    override var sharingType: NSWindow.SharingType {
        get { sharingTypeSets.last ?? super.sharingType }
        set {
            sharingTypeSets.append(newValue)
            super.sharingType = newValue
        }
    }
}

@MainActor
final class CovM2Host {
    let window: CovM2Window
    let hosting: NSHostingView<AnyView>

    /// Windows that existed before this host, so the sheets it presents can be told apart.
    private let windowsAtStart: Set<ObjectIdentifier>

    init(_ view: some View, size: CGSize = CGSize(width: 1100, height: 760), fixedFrame: Bool = true) {
        Self.enableAccessibilityTree()
        windowsAtStart = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        window = CovM2Window(
            contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let root = fixedFrame ? AnyView(view.frame(width: size.width, height: size.height)) : AnyView(view)
        hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        spin()
    }

    /// SwiftUI builds its accessibility tree only once an assistive client
    /// asks for it; these app attributes are what such a client sets. They
    /// change nothing outside this test process. Set again before every
    /// read: lane M1's reader, running beside these suites in the same
    /// process, turns `AXEnhancedUserInterface` off after each of its reads.
    static func enableAccessibilityTree() {
        let app = NSApplication.shared
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
        _ = app.perform(selector, with: NSNumber(value: true), with: "AXManualAccessibility")
    }

    /// Lays out and lets queued main-thread work run once.
    func spin(_ seconds: TimeInterval = 0.01) {
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        hosting.layoutSubtreeIfNeeded()
    }

    /// Lets SwiftUI and tasks started by the view settle.
    func settle(_ rounds: Int = 6) async {
        for _ in 0..<rounds {
            spin()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Resign keyboard focus before reading the tree. With a text field's
    /// field editor active, reading some nodes (seen on the onboarding Confirm
    /// step) recurses in SwiftUI's accessibility resolution until the stack
    /// overflows. Tests that need a focused field turn this off.
    var resignsFocusBeforeReading = true

    var tree: CovM2Tree {
        if resignsFocusBeforeReading, window.firstResponder !== window {
            window.makeFirstResponder(nil)
            spin()
        }
        // A rendered view always exposes something; an empty tree means the
        // accessibility attributes were turned off meanwhile (see
        // `enableAccessibilityTree`), so they are set again and the tree rebuilt.
        for _ in 0..<5 {
            Self.enableAccessibilityTree()
            let tree = CovM2Tree(root: hosting)
            if !tree.elements.isEmpty { return tree }
            spin(0.02)
        }
        Self.enableAccessibilityTree()
        return CovM2Tree(root: hosting)
    }

    /// Waits until the rendered tree satisfies the condition, as long as the
    /// shared `waitUntil` bound (20 s): a loaded host renders slowly.
    func waitFor(timeout: TimeInterval = 20, _ condition: (CovM2Tree) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            await settle(2)
            if condition(tree) { return true }
            if Date() > deadline { return false }
        }
    }

    /// Presses the button with this title once it is shown and enabled,
    /// and lets the result settle.
    @discardableResult
    func press(_ title: String, timeout: TimeInterval = 20) async -> Bool {
        guard await waitFor(timeout: timeout, { $0.button(title)?.enabled == true }), let button = tree.button(title) else { return false }
        let pressed = button.press()
        await settle()
        return pressed
    }

    func close() {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.makeFirstResponder(nil)
        window.contentView = nil
        window.close()
    }

    // MARK: Table rows

    /// The rows of every table and list in the view. They are laid out
    /// offscreen, but not part of the window's accessibility tree.
    var rowsTree: CovM2Tree {
        if resignsFocusBeforeReading, window.firstResponder !== window {
            window.makeFirstResponder(nil)
            spin()
        }
        Self.enableAccessibilityTree()
        hosting.layoutSubtreeIfNeeded()
        var rows: [NSObject] = []
        for table in Self.tables(in: hosting) {
            let visible = table.rows(in: table.visibleRect)
            for row in visible.location..<(visible.location + visible.length) {
                if let view = table.rowView(atRow: row, makeIfNecessary: false) { rows.append(view) }
            }
        }
        return CovM2Tree(roots: rows)
    }

    /// Every table and list in the view.
    var tables: [NSTableView] { Self.tables(in: hosting) }

    static func tables(in view: NSView) -> [NSTableView] {
        var result: [NSTableView] = []
        if let table = view as? NSTableView { result.append(table) }
        for subview in view.subviews { result += tables(in: subview) }
        return result
    }

    /// Waits until the table rows satisfy the condition.
    func waitForRows(timeout: TimeInterval = 20, _ condition: (CovM2Tree) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            await settle(2)
            if condition(rowsTree) { return true }
            if Date() > deadline { return false }
        }
    }

    // MARK: Sheets

    /// Windows that SwiftUI or AppKit presented for this window: an attached
    /// sheet (alerts and confirmation dialogs), and the windows SwiftUI makes
    /// for `.sheet` content, which it does not attach to a window that is
    /// never on screen. Newest first. A dismissed SwiftUI sheet window keeps
    /// its last content, so tests check dismissal on the model.
    var presentedWindows: [NSWindow] {
        var result: [NSWindow] = []
        if let sheet = window.attachedSheet { result.append(sheet) }
        for other in NSApplication.shared.windows.reversed()
        where other !== window && !windowsAtStart.contains(ObjectIdentifier(other))
            && String(describing: type(of: other)).contains("SheetPresentation") {
            result.append(other)
        }
        return result
    }

    /// The accessibility tree of each presented window, newest first.
    var sheetTrees: [CovM2Tree] {
        presentedWindows.compactMap { presented in
            guard let content = presented.contentView else { return nil }
            for _ in 0..<5 {
                Self.enableAccessibilityTree()
                let tree = CovM2Tree(root: content)
                if !tree.elements.isEmpty { return tree }
                spin(0.02)
            }
            return CovM2Tree(root: content)
        }
    }

    /// The newest presented window's tree that satisfies the condition.
    func sheetTree(where condition: (CovM2Tree) -> Bool) -> CovM2Tree? {
        sheetTrees.first(where: condition)
    }

    /// Waits until a presented window's tree satisfies the condition.
    func waitForSheet(timeout: TimeInterval = 20, _ condition: (CovM2Tree) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            await settle(2)
            if sheetTree(where: condition) != nil { return true }
            if Date() > deadline { return false }
        }
    }

    /// Presses a button of the newest presented window that shows it enabled.
    @discardableResult
    func pressInSheet(_ title: String, timeout: TimeInterval = 20) async -> Bool {
        let enabled: (CovM2Tree) -> Bool = { $0.button(title)?.enabled == true }
        guard await waitForSheet(timeout: timeout, enabled),
              let button = sheetTree(where: enabled)?.button(title) else { return false }
        let pressed = button.press()
        await settle()
        return pressed
    }
}

/// The scenario the snapshot tool uses for each gallery screen
/// (mirrors `SnapshotJob.scenario(for:)`, which lives in an executable target).
func covM2Scenario(for screen: GalleryScreen) -> PreviewScenario {
    let base: PreviewScenario
    switch screen.start {
    case .firstRun: base = .firstRun
    case .locked: base = .locked
    case .unlockedEmpty: base = .emptyWalletList
    case .unlocked:
        switch screen {
        case .networks: base = .balanceFailure
        case .sendProgress: base = PreviewScenario(transferOutcome: .stallsAfterBroadcast)
        case .sendFailed: base = .transferFailsAtInclusion
        case .sendOutcomeUnknown: base = .transferOutcomeUnknown
        default: base = .standard
        }
    }
    return base.instant()
}

let covM2Inputs = GalleryHost.Inputs(
    password: PreviewWalletServices.samplePassword,
    recipient: PreviewSampleData.sampleRecipientPolkadot,
    wrongNetworkRecipient: PreviewSampleData.sampleRecipientKusama,
    importWords: PreviewWalletServices.samplePhrase(.words12)
)

/// A prepared gallery screen rendered offscreen.
@MainActor
struct CovM2Gallery {
    let host: GalleryHost
    let window: CovM2Host

    static func render(
        _ screen: GalleryScreen,
        scenario: PreviewScenario? = nil,
        size: CGSize = CGSize(width: 1100, height: 760),
        configure: (AppSettings) -> Void = { _ in }
    ) async throws -> CovM2Gallery {
        let services = PreviewWalletServices.make(scenario: scenario ?? covM2Scenario(for: screen))
        let settings = makeSettings()
        configure(settings)
        let host = GalleryHost(screen: screen, services: services, settings: settings, inputs: covM2Inputs)
        let prepared = await host.prepare()
        try #require(prepared, "gallery screen \(screen.rawValue) did not reach its state")
        let window = CovM2Host(host.view, size: size)
        await window.settle(10)
        return CovM2Gallery(host: host, window: window)
    }

    var tree: CovM2Tree { window.tree }
    var app: AppModel { host.app }

    func close() { window.close() }
}

/// Observable values a test hands to a view as bindings.
@MainActor
@Observable
final class CovM2Flag {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

@MainActor
@Observable
final class CovM2Text {
    var value: String
    init(_ value: String) { self.value = value }
}
