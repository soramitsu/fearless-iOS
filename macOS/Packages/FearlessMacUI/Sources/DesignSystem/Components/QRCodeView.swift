import AppKit
import SwiftUI

/// QR codes in the brand's style, drawn by the same renderer as on iPhone.
public enum QRCode {
    private static let store = QRImageStore(limit: 16)

    /// The branded code with its quiet zone, `side` pixels wide. Nil for an
    /// empty payload. A view rebuilt for an unrelated change asks again for
    /// the same code, so recent ones are kept instead of drawn anew.
    @MainActor public static func image(for payload: String, side: Int = 416) -> CGImage? {
        guard !payload.isEmpty, side > 0 else { return nil }
        let key = QRImageStore.Key(payload: payload, side: side)
        if let cached = store.image(for: key) { return cached }
        guard let matrix = try? WalletQRCodeMatrix(payload: Data(payload.utf8)),
              let image = try? WalletQRCodeRenderer.brand.image(for: matrix, side: side, badge: badge(side: side))
        else { return nil }
        store.insert(image, for: key)
        return image
    }

    /// The crest badge at the size it gets in a code `side` pixels wide.
    @MainActor private static func badge(side: Int) -> CGImage? {
        let diameter = (CGFloat(side) * WalletQRCodeRenderer.Layout.badgeDiameter).rounded(.up)
        return ImageRenderer(content: CrestBadge(size: diameter)).cgImage
    }

    /// Forgets the codes drawn so far, with the rest of the wallet's data on lock.
    public static func forgetDrawnCodes() {
        store.removeAll()
    }

    /// How many codes are kept now.
    static var keptCodeCount: Int { store.count }

    /// True while a code for `payload` is kept, at any size.
    static func isKept(_ payload: String) -> Bool { store.contains(payload) }
}

extension WalletQRCodeRenderer {
    /// The badge's own light on the code: pink next to it, through its plum, to ink at the corners.
    @MainActor static let brand = WalletQRCodeRenderer(
        glow: [
            GlowStop(location: 0.32, color: NSColor(BrandPalette.pinkActive).cgColor),
            GlowStop(location: 0.66, color: NSColor(BrandPalette.badgePlum).cgColor),
            GlowStop(location: 1, color: NSColor(BrandPalette.ink).cgColor)
        ],
        field: NSColor(Color(hex: 0xFFFFFF)).cgColor
    )
}

/// Recent QR images by payload and size. The lock guards the dictionary.
private final class QRImageStore: @unchecked Sendable {
    struct Key: Hashable {
        let payload: String
        let side: Int
    }

    private let limit: Int
    private let lock = NSLock()
    private var images: [Key: CGImage] = [:]
    private var order: [Key] = []

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { lock.withLock { images.count } }

    func contains(_ payload: String) -> Bool {
        lock.withLock { images.keys.contains { $0.payload == payload } }
    }

    func image(for key: Key) -> CGImage? {
        lock.withLock { images[key] }
    }

    func insert(_ image: CGImage, for key: Key) {
        lock.withLock {
            if images.updateValue(image, forKey: key) == nil { order.append(key) }
            while order.count > limit {
                images.removeValue(forKey: order.removeFirst())
            }
        }
    }

    func removeAll() {
        lock.withLock {
            images.removeAll()
            order.removeAll()
        }
    }
}

/// The branded QR code of an address, drawn for the exact pixels it covers.
/// It is always dark on a white card that includes the quiet zone, so it
/// scans in light and dark appearance.
public struct QRCodeView: View {
    private let payload: String
    @Environment(\.displayScale) private var displayScale

    public init(_ payload: String) {
        self.payload = payload
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Color.white
                if let image = QRCode.image(for: payload, side: Int((side * displayScale).rounded())) {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .interpolation(.high)
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: side * 0.4))
                        .foregroundStyle(.gray)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: side * 0.06, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("QR code of the address")
        .accessibilityAddTraits(.isImage)
    }
}
