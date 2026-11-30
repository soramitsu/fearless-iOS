import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import DesignSystem

/// Every M3 suite runs inside this one, one test at a time, so the lane's
/// rendering never crowds other suites off the main actor.
@Suite(.serialized)
struct CovM3UI {}

/// One element of a hosted view's accessibility tree.
@MainActor
struct CovM3Node {
    let role: String
    let label: String
    let value: String
    let title: String
    let help: String
    let object: NSObject

    /// Everything the element says, for text searches.
    var text: String { [label, value, title, help].filter { !$0.isEmpty }.joined(separator: " | ") }

    var isButton: Bool { role == NSAccessibility.Role.button.rawValue }

    /// Presses the element as VoiceOver would.
    @discardableResult
    func press() -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}

/// A SwiftUI view in a window that is never ordered in and sits far outside
/// every display, so `onAppear`, `onChange` and `task` run without anything
/// reaching the screen.
@MainActor
final class CovM3Window {
    let window: NSWindow
    let host: NSHostingView<AnyView>

    init(_ view: some View, size: CGSize = CGSize(width: 480, height: 360), appearance: NSAppearance.Name? = .aqua) {
        CovM3AX.enableTree()
        window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -40_000, y: -40_000), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: AnyView(view))
        host.sizingOptions = []
        if let appearance { host.appearance = NSAppearance(named: appearance) }
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
    }

    /// Lets SwiftUI update and queued main-actor work run.
    func pump(_ seconds: TimeInterval = 0.02) async {
        spin()
        try? await Task.sleep(for: .seconds(seconds))
        host.layoutSubtreeIfNeeded()
    }

    private func spin() {
        host.layoutSubtreeIfNeeded()
        host.display()
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }

    /// Pumps until the condition holds or the time is up.
    func settle(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            await pump()
        }
        return true
    }

    func nodes() -> [CovM3Node] { CovM3AX.nodes(in: host) }

    func node(label: String) -> CovM3Node? { nodes().first { $0.label == label } }

    func labels() -> [String] { nodes().map(\.label).filter { !$0.isEmpty } }

    func contains(_ text: String) -> Bool { nodes().contains { $0.text.contains(text) } }

    func button(_ label: String) -> CovM3Node? {
        nodes().first { $0.isButton && ($0.label == label || $0.title == label) }
    }

    func close() {
        window.makeFirstResponder(nil)
        window.contentView = nil
        window.close()
    }
}

@MainActor
enum CovM3AX {
    private static var enabled = false

    /// SwiftUI builds its accessibility tree only once an assistive client
    /// asks for it; these app attributes are what such a client sets. They
    /// change nothing outside this test process.
    static func enableTree() {
        let app = NSApplication.shared
        guard !enabled else { return }
        enabled = true
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
        _ = app.perform(selector, with: NSNumber(value: true), with: "AXManualAccessibility")
    }

    /// Reads an accessibility getter by key, only when the node has it
    /// (SwiftUI's nodes do not bridge to the protocol type).
    static func read(_ object: NSObject, _ key: String) -> Any? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key)
    }

    static func string(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let attributed as NSAttributedString: return attributed.string
        case let number as NSNumber: return number.stringValue
        case nil: return ""
        default: return "\(value!)"
        }
    }

    static func nodes(in root: NSView) -> [CovM3Node] {
        var result: [CovM3Node] = []
        var seen: Set<ObjectIdentifier> = []
        func visit(_ children: [Any], depth: Int) {
            guard depth < 60 else { return }
            for child in children {
                guard let object = child as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
                // Selectable text's interaction view recurses forever when its
                // children are asked for their label; its text is read elsewhere.
                if let view = object as? NSView, String(describing: type(of: view)).contains("TextInteraction") { continue }
                if object.responds(to: NSSelectorFromString("accessibilityRole")) {
                    let value = string(read(object, "accessibilityValue"))
                    result.append(CovM3Node(
                        role: string(read(object, "accessibilityRole")),
                        label: string(read(object, "accessibilityLabel")),
                        value: value.isEmpty ? string(read(object, "accessibilityValueDescription")) : value,
                        title: string(read(object, "accessibilityTitle")),
                        help: string(read(object, "accessibilityHelp")),
                        object: object
                    ))
                }
                let next = (object as? NSView)?.accessibilityChildren() ?? (read(object, "accessibilityChildren") as? [Any] ?? [])
                visit(next, depth: depth + 1)
            }
        }
        visit(root.accessibilityChildren() ?? [], depth: 0)
        return result
    }
}

/// An RGBA copy of a rendered image, top row first.
struct CovM3Pixels {
    struct RGBA: Equatable {
        let r: Int, g: Int, b: Int, a: Int
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        bytes = buffer
    }

    /// Un-premultiplied colour at a point, `y` from the top.
    func at(_ x: Int, _ y: Int) -> RGBA {
        let i = (y * width + x) * 4
        let a = Int(bytes[i + 3])
        guard a > 0 else { return RGBA(r: 0, g: 0, b: 0, a: 0) }
        func un(_ v: UInt8) -> Int { min(255, Int(v) * 255 / a) }
        return RGBA(r: un(bytes[i]), g: un(bytes[i + 1]), b: un(bytes[i + 2]), a: a)
    }

    func count(in rect: CGRect? = nil, _ predicate: (RGBA) -> Bool) -> Int {
        let area = rect ?? CGRect(x: 0, y: 0, width: width, height: height)
        var total = 0
        for y in max(0, Int(area.minY)) ..< min(height, Int(area.maxY)) {
            for x in max(0, Int(area.minX)) ..< min(width, Int(area.maxX)) where predicate(at(x, y)) {
                total += 1
            }
        }
        return total
    }

    /// Pixels with any visible ink.
    func inked(in rect: CGRect? = nil, alpha: Int = 24) -> Int { count(in: rect) { $0.a > alpha } }

    /// Warm pixels: red clearly above blue (gold, ember, pink, red).
    func warm(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 40 && $0.r > $0.b + 50 } }

    /// Gold pixels: red and green high, blue low.
    func gold(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 40 && $0.r > 170 && $0.g > 120 && $0.b < $0.g - 30 } }

    /// Red failure pixels: red far above green and blue.
    func red(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 40 && $0.r > 150 && $0.r > $0.g + 70 && $0.r > $0.b + 50 } }

    /// Cyan pixels: green and blue far above red.
    func cyan(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 40 && $0.g > $0.r + 60 && $0.b > $0.r + 40 } }

    /// Dark pixels (QR modules, ink).
    func dark(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 200 && $0.r < 60 && $0.g < 60 && $0.b < 60 } }

    /// White pixels.
    func white(in rect: CGRect? = nil) -> Int { count(in: rect) { $0.a > 200 && $0.r > 235 && $0.g > 235 && $0.b > 235 } }

    /// Bounding box of the inked pixels; nil when nothing is drawn.
    func inkBounds(alpha: Int = 24) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0 ..< height {
            for x in 0 ..< width where at(x, y).a > alpha {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// Mean row of the inked pixels (top is 0); nil when nothing is drawn.
    func centroidY(alpha: Int = 24) -> Double? {
        var sum = 0.0, total = 0
        for y in 0 ..< height {
            for x in 0 ..< width where at(x, y).a > alpha {
                sum += Double(y)
                total += 1
            }
        }
        return total == 0 ? nil : sum / Double(total)
    }

    /// Pixels close to an sRGB colour.
    func near(_ hex: UInt32, tolerance: Int = 40, alpha: Int = 120, in rect: CGRect? = nil) -> Int {
        let r = Int(hex >> 16 & 0xFF), g = Int(hex >> 8 & 0xFF), b = Int(hex & 0xFF)
        return count(in: rect) { $0.a > alpha && abs($0.r - r) <= tolerance && abs($0.g - g) <= tolerance && abs($0.b - b) <= tolerance }
    }

    /// Pixels whose channels differ by more than `tolerance`.
    func changedPixels(from other: CovM3Pixels, tolerance: Int = 8) -> Int {
        guard width == other.width, height == other.height else { return width * height }
        var total = 0
        for y in 0 ..< height {
            for x in 0 ..< width {
                let a = at(x, y), b = other.at(x, y)
                if abs(a.r - b.r) > tolerance || abs(a.g - b.g) > tolerance || abs(a.b - b.b) > tolerance || abs(a.a - b.a) > tolerance {
                    total += 1
                }
            }
        }
        return total
    }

    func differs(from other: CovM3Pixels) -> Bool {
        width != other.width || height != other.height || bytes != other.bytes
    }
}

@MainActor
extension CovM3Window {
    /// What the hosting view draws, through AppKit's display cache.
    func snapshot() -> CovM3Pixels? {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.cgImage.flatMap(CovM3Pixels.init)
    }
}

@MainActor
enum CovM3Render {
    /// Renders a view offscreen with `ImageRenderer`, which runs `Canvas`
    /// drawing closures (a hosting view that is never drawn does not).
    static func pixels(
        _ view: some View,
        size: CGSize,
        scale: CGFloat = 1,
        scheme: ColorScheme = .light
    ) async -> CovM3Pixels? {
        // Let other main-actor tests run between renders.
        await Task.yield()
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
        renderer.scale = scale
        renderer.isOpaque = false
        return renderer.cgImage.flatMap(CovM3Pixels.init)
    }

    /// Draws straight into a canvas the size given.
    static func canvas(size: CGSize, scale: CGFloat = 1, _ draw: @escaping (inout GraphicsContext, CGSize) -> Void) async -> CovM3Pixels? {
        await pixels(Canvas { context, canvasSize in draw(&context, canvasSize) }, size: size, scale: scale)
    }

    /// Resolves a SwiftUI colour to sRGB components under an appearance.
    static func components(_ color: Color, appearance: NSAppearance.Name = .aqua) -> (r: Int, g: Int, b: Int)? {
        var result: (Int, Int, Int)?
        let resolve = {
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            result = (Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        }
        if let named = NSAppearance(named: appearance) {
            named.performAsCurrentDrawingAppearance(resolve)
        } else {
            resolve()
        }
        return result.map { (r: $0.0, g: $0.1, b: $0.2) }
    }

    static func hex(_ color: Color, appearance: NSAppearance.Name = .aqua) -> UInt32? {
        components(color, appearance: appearance).map { UInt32($0.r) << 16 | UInt32($0.g) << 8 | UInt32($0.b) }
    }
}
