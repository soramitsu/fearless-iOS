import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// QR generation with Core Image.
public enum QRCode {
    private static let store = QRImageStore(limit: 16)

    /// One pixel per module, black on white, including the generator's
    /// one-module margin. Nil for an empty payload. A view rebuilt for an
    /// unrelated change asks again for the same payload, so recent codes are
    /// kept instead of drawn anew each time.
    public static func image(for payload: String) -> CGImage? {
        guard !payload.isEmpty, let data = payload.data(using: .utf8) else { return nil }
        if let cached = store.image(for: payload) { return cached }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = store.render(output) else { return nil }
        store.insert(image, for: payload)
        return image
    }

    /// Number of modules along one side of the generated image.
    public static func moduleCount(for payload: String) -> Int? {
        image(for: payload)?.width
    }

    /// Forgets the codes drawn so far, with the rest of the wallet's data on lock.
    public static func forgetDrawnCodes() {
        store.removeAll()
    }

    /// How many codes are kept now.
    static var keptCodeCount: Int { store.count }

    /// True while the code for `payload` is kept.
    static func isKept(_ payload: String) -> Bool { store.image(for: payload) != nil }
}

/// Recent QR images by payload, and the one Core Image context that draws
/// them: creating a context cost about 12 ms each time a view was rebuilt,
/// far more than drawing the code. Contexts are safe to share between
/// threads; the lock guards the dictionary.
private final class QRImageStore: @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    private var images: [String: CGImage] = [:]
    private var order: [String] = []

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { lock.withLock { images.count } }

    func render(_ output: CIImage) -> CGImage? {
        context.createCGImage(output, from: output.extent)
    }

    func image(for payload: String) -> CGImage? {
        lock.withLock { images[payload] }
    }

    func insert(_ image: CGImage, for payload: String) {
        lock.withLock {
            if images.updateValue(image, forKey: payload) == nil { order.append(payload) }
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

/// A QR code that stays crisp at any size: modules are scaled without
/// smoothing. It is always dark on a white card with a quiet zone, so it
/// scans in light and dark appearance.
public struct QRCodeView: View {
    private let payload: String
    private let image: CGImage?

    public init(_ payload: String) {
        self.payload = payload
        self.image = QRCode.image(for: payload)
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.06, style: .continuous)
                    .fill(.white)
                if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(1, contentMode: .fit)
                        .padding(side * 0.07)
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: side * 0.4))
                        .foregroundStyle(.gray)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("QR code of the address")
        .accessibilityAddTraits(.isImage)
    }
}
