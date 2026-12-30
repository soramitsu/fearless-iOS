import AppKit
import SwiftUI

/// Polkaswap's own artwork, copied by `macOS/scripts/sync-polkaswap-artwork.py`.
@MainActor
private enum PolkaswapImage {
    static let flower = load("polkaswap-flower")
    static let name = load("polkaswap-name")

    private static func load(_ name: String) -> NSImage? {
        DesignSystemResources.url(forResource: name, withExtension: "svg", subdirectory: "Brand").flatMap(NSImage.init(contentsOf:))
    }
}

/// Polkaswap's flower in its own pink. On a selected row, whose fill is as
/// pink as the flower, it takes the row's text colour.
public struct PolkaswapFlower: View {
    private let size: CGFloat

    @Environment(\.backgroundProminence) private var prominence

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        if let flower = PolkaswapImage.flower {
            Image(nsImage: flower)
                .resizable()
                .renderingMode(prominence == .increased ? .template : .original)
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Polkaswap's full logo. The name follows the text colour, as it does on polkaswap.io.
public struct PolkaswapLogo: View {
    private let height: CGFloat

    public init(height: CGFloat) {
        self.height = height
    }

    public var body: some View {
        // The published drawing is 172 by 46; the flower fills the top right 38.46.
        let scale = height / 46
        ZStack(alignment: .topTrailing) {
            if let name = PolkaswapImage.name {
                Image(nsImage: name)
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .foregroundStyle(Color.adaptive(light: 0x0D0248, dark: 0xFAF6FF))
            }
            PolkaswapFlower(size: 38.46 * scale)
        }
        .frame(width: 172 * scale, height: height)
        .accessibilityElement()
        .accessibilityLabel("Polkaswap")
        .accessibilityAddTraits(.isImage)
    }
}

/// The logo Polkaswap lists for a SORA token. It is looked up by asset ID and
/// never by symbol, because any issuer can reuse a symbol. A token that joined
/// the list after this build shows its initials.
public struct SoraTokenIcon: View {
    private let assetID: String
    private let symbol: String
    private let size: CGFloat

    public init(assetID: String, symbol: String, size: CGFloat = 28) {
        self.assetID = assetID
        self.symbol = symbol
        self.size = size
    }

    public var body: some View {
        ZStack {
            if let icon = IconLibrary.polkaswapIcon(assetID: assetID) {
                // Some logos have cut-outs that expect a white page behind them.
                Circle().fill(.white)
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFill()
            } else {
                Circle().fill(IconLibrary.monogramColor(for: assetID))
                Monogram(text: symbol, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}
