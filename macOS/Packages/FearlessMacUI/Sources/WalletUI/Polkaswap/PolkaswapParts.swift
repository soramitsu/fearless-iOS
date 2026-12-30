import DesignSystem
import SwiftUI
import WalletCore

/// What the selected wallet holds and what the tokens cost, read from the portfolio.
struct PolkaswapHoldings {
    /// What can be spent of a token; nil while it is not known.
    var balance: @MainActor (PolkaswapAsset) -> TokenAmount? = { _ in nil }
    var price: @MainActor (PolkaswapAsset) -> AssetPrice? = { _ in nil }

    @MainActor func value(of amount: TokenAmount?, in asset: PolkaswapAsset) -> (Decimal, FiatCurrency)? {
        guard let amount, let price = price(asset) else { return nil }
        return (amount.fiatValue(unitPrice: price.value), price.currency)
    }
}

extension TokenAmount {
    /// Fraction digits that say enough at a glance: four, or four after the leading zeros of a small amount.
    var glanceDigits: Int {
        guard integerDigits == "0" else { return min(4, decimals) }
        return min(decimals, fractionDigits.prefix { $0 == "0" }.count + 4)
    }

    /// The amount cut to `glanceDigits`, never rounded up.
    var shortened: TokenAmount {
        let cut = decimals - glanceDigits
        return TokenAmount(units: String(units.dropLast(cut)) + String(repeating: "0", count: min(cut, units.count)), decimals: decimals) ?? self
    }
}

enum PolkaswapText {
    static func glance(_ amount: TokenAmount, _ asset: PolkaswapAsset) -> String {
        amount.formatted(maximumFractionDigits: amount.glanceDigits) + " " + asset.symbol
    }

    static func exact(_ amount: TokenAmount, _ asset: PolkaswapAsset) -> String {
        amount.formatted(maximumFractionDigits: asset.decimals) + " " + asset.symbol
    }

    static func percent(basisPoints: UInt16) -> String {
        (Decimal(basisPoints) / 10_000).formatted(.percent.precision(.fractionLength(0...2)))
    }

    static func impact(_ share: Decimal) -> String {
        guard share >= Decimal(string: "0.0001") ?? 0 else { return "< " + percent(basisPoints: 1) }
        return share.formatted(.percent.precision(.fractionLength(0...2)))
    }

    /// `1 XOR = 965.2 VAL`
    static func rate(_ quote: PolkaswapQuote, inverted: Bool) -> String {
        let paid = (quote.request.amount.decimalValue, quote.request.input.symbol)
        let returned = (quote.expectedOutput.decimalValue, quote.request.output.symbol)
        let (unit, other) = inverted ? (returned, paid) : (paid, returned)
        guard unit.0 > 0 else { return "—" }
        return "1 \(unit.1) = " + (other.0 / unit.0).formatted(.number.precision(.significantDigits(1...6))) + " " + other.1
    }

    /// The symbols a trade passes through. A token the list does not name shows its asset ID.
    static func route(_ quote: PolkaswapQuote, among assets: [PolkaswapAsset]) -> String {
        guard !quote.route.isEmpty else { return "—" }
        return quote.route.map { id in
            assets.first { $0.id == id }?.symbol ?? AddressFormat.truncated(id, head: 8, tail: 4)
        }.joined(separator: " → ")
    }

    static func fees(_ quote: PolkaswapQuote) -> String {
        guard let fees = quote.liquidityFees else { return "—" }
        guard !fees.isEmpty else { return "None" }
        return fees.map { glance($0.amount, $0.asset) }.joined(separator: " + ")
    }
}

/// How much a trade moves the price, and from where that deserves a warning.
enum PriceImpactLevel {
    case low, high, severe

    init(_ share: Decimal) {
        switch share {
        case ..<(Decimal(string: "0.01") ?? 0): self = .low
        case ..<(Decimal(string: "0.05") ?? 0): self = .high
        default: self = .severe
        }
    }

    var color: Color {
        switch self {
        case .low: return .primary
        case .high: return BrandColor.warning
        case .severe: return BrandColor.failure
        }
    }
}

/// The panel of the swap page and of its review.
struct SwapPanel<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(BrandColor.card)
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 6)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.08), lineWidth: contrast == .increased ? 1 : 0.5)
            }
    }
}

/// One line of figures: the name on the left, the value on the right.
struct SwapRow<Value: View>: View {
    let title: String
    let explanation: String
    let value: Value

    init(_ title: String, help: String = "", @ViewBuilder value: () -> Value) {
        self.title = title
        explanation = help
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            value
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
        .help(explanation)
        .accessibilityElement(children: .combine)
    }
}

/// The big button at the foot of the panel.
struct SwapButton: View {
    let title: String
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isWorking { ProgressView().controlSize(.small).accessibilityHidden(true) }
                Text(title).font(.title3.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 30)
        }
        .brandProminentButton()
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
    }
}

/// Slippage: the usual three choices, or any other the engine accepts.
struct SlippageSettings: View {
    @Binding var basisPoints: UInt16

    @State private var custom = ""

    static let choices: [UInt16] = [10, 50, 100]

    /// A percentage with up to two decimals is a whole number of basis points.
    static func basisPoints(_ text: String) -> UInt16? {
        TokenAmount(decimalString: text, decimals: 2).flatMap { UInt16($0.units) }.flatMap { (1...500).contains($0) ? $0 : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Slippage tolerance").font(.headline)
            Text("The swap fails if the price gets worse by more than this before it goes through.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Slippage tolerance", selection: $basisPoints) {
                ForEach(Self.choices, id: \.self) { Text(PolkaswapText.percent(basisPoints: $0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Text("Custom")
                Spacer()
                TextField("Custom slippage", text: $custom, prompt: Text(verbatim: "0"))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                Text(verbatim: "%").foregroundStyle(.secondary)
            }
            if !custom.isEmpty, Self.basisPoints(custom) == nil {
                InlineMessage("Enter 0.01 to 5 percent.", kind: .error)
            } else if basisPoints > 100 {
                InlineMessage("You may receive up to \(PolkaswapText.percent(basisPoints: basisPoints)) less than the price shown.", kind: .warning)
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear {
            if !Self.choices.contains(basisPoints) {
                custom = (Decimal(basisPoints) / 100).formatted(.number.precision(.fractionLength(0...2)))
            }
        }
        .onChange(of: custom) { _, text in
            if let value = Self.basisPoints(text) { basisPoints = value }
        }
        .onChange(of: basisPoints) { _, value in
            // A choice from the three replaces what was typed.
            if Self.choices.contains(value), Self.basisPoints(custom) != value { custom = "" }
        }
    }
}
