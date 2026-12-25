import DesignSystem
import SwiftUI
import WalletCore

/// The swap page: two token fields with a live price between them, as on polkaswap.io.
struct PolkaswapView: View {
    @Bindable var model: PolkaswapModel
    var chain: Chain?
    var holdings = PolkaswapHoldings()
    let openExplorer: (URL?) -> Void

    @Environment(\.appearsActive) private var appearsActive

    static let width: CGFloat = 480

    var body: some View {
        if let reason = model.unavailableReason {
            EmptyStateView("Polkaswap unavailable", message: reason, systemImage: "arrow.left.arrow.right")
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    if let stop = model.earlierTransfer {
                        EarlierTransferView(stop: stop, chain: chain, acknowledge: { receipts in
                            Task { await model.acknowledge(receipts) }
                        }, dismiss: model.dismissEarlierTransfer)
                    }
                    switch model.stage {
                    case .form: PolkaswapForm(model: model, holdings: holdings)
                    case .review, .approving:
                        if let quote = model.quote { PolkaswapReviewView(model: model, quote: quote, holdings: holdings) }
                    case .submitted: PolkaswapProgressView(model: model, openExplorer: openExplorer)
                    }
                }
                .frame(maxWidth: Self.width)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .onAppear { Task { await model.loadAssets() } }
            .task(id: appearsActive) {
                while appearsActive, !Task.isCancelled {
                    model.keepPriceCurrent()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }
}

/// The form: pay, receive, the figures of the price and one button that says what is missing.
struct PolkaswapForm: View {
    @Bindable var model: PolkaswapModel
    let holdings: PolkaswapHoldings

    @State private var showsSlippage = false
    @State private var rateInverted = false
    @State private var showsDetails = true
    @FocusState private var amountFocused: Bool

    var body: some View {
        SwapPanel {
            header
            if model.assets.count >= 2 {
                fields
                messages
                figures
                button
            } else if model.whitelistState == .loading || model.whitelistState == .idle {
                ProgressView("Loading tokens…").frame(maxWidth: .infinity, minHeight: 220)
            } else {
                VStack(spacing: 12) {
                    InlineMessage(model.whitelistState.errorMessage ?? "Polkaswap lists no pair to swap right now.", kind: .warning)
                    Button("Try Again") { Task { await model.loadAssets(refresh: true) } }
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            }
        }
        if let quote = model.quote, model.assets.count >= 2 {
            details(quote)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            PolkaswapLogo(height: 34)
            Spacer()
            if model.isQuoting {
                ProgressView().controlSize(.small).accessibilityLabel("Getting quote")
            } else {
                Button("Refresh price", systemImage: "arrow.clockwise", action: model.requestQuote)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(model.request == nil)
                    .help("Refresh price")
            }
            Button {
                showsSlippage = true
            } label: {
                Label(PolkaswapText.percent(basisPoints: model.slippageBps), systemImage: "slider.horizontal.3").monospacedDigit()
            }
            .buttonBorderShape(.capsule)
            .help("Slippage tolerance")
            .accessibilityLabel("Slippage tolerance")
            .accessibilityValue(PolkaswapText.percent(basisPoints: model.slippageBps))
            .popover(isPresented: $showsSlippage, arrowEdge: .bottom) { SlippageSettings(basisPoints: $model.slippageBps) }
        }
    }

    // MARK: Tokens

    private var fields: some View {
        // Both fields keep a line for the value or neither does, so the button between them stays centred.
        let showsValue = holdings.price(model.input) != nil || holdings.price(model.output) != nil
        return VStack(spacing: 6) {
            SwapField(title: "From", model: model, asset: $model.input, holdings: holdings, amount: model.parsedAmount,
                      showsValue: showsValue, isFocused: amountFocused, useMaximum: model.useMaximum) {
                TextField("Amount in \(model.input.symbol)", text: $model.amountText, prompt: Text(verbatim: "0").foregroundStyle(.tertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: Self.fontSize(model.amountText.count), weight: .semibold).monospacedDigit())
                    .focused($amountFocused)
                    .accessibilityLabel("Amount in \(model.input.symbol)")
            }
            SwapField(title: "To", model: model, asset: $model.output, holdings: holdings, amount: model.quote?.expectedOutput,
                      showsValue: showsValue) {
                let text = model.quote.map { $0.expectedOutput.formatted(maximumFractionDigits: $0.expectedOutput.glanceDigits) }
                Text(text ?? "0")
                    .font(.system(size: Self.fontSize(text?.count ?? 1), weight: .semibold).monospacedDigit())
                    .foregroundStyle(text == nil ? .tertiary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .textSelection(.enabled)
                    .accessibilityLabel(text.map { "Estimated return \($0) \(model.output.symbol)" } ?? "No price yet")
            }
        }
        .overlay {
            Button("Switch tokens", systemImage: "arrow.up.arrow.down", action: model.flip)
                .labelStyle(.iconOnly)
                .buttonStyle(FlipButtonStyle())
                .help("Switch tokens")
        }
        .onAppear { amountFocused = true }
    }

    /// Long amounts shrink so every digit stays in view.
    private static func fontSize(_ length: Int) -> CGFloat {
        switch length {
        case ...11: return 30
        case ...16: return 22
        default: return 16
        }
    }

    @ViewBuilder private var messages: some View {
        if model.action(balance: nil, feeBalance: nil) == .fixAmount {
            InlineMessage("Enter a positive amount with up to \(model.input.decimals) decimal places.", kind: .error)
        }
        if let issue = model.pairIssue { InlineMessage(issue, kind: .info) }
        if let error = model.error { InlineMessage(error, kind: .error) }
    }

    // MARK: Figures

    private var figures: some View {
        VStack(spacing: 9) {
            SwapRow("Price") {
                if let quote = model.quote {
                    Button { rateInverted.toggle() } label: {
                        HStack(spacing: 5) {
                            Text(PolkaswapText.rate(quote, inverted: rateInverted))
                            Image(systemName: "arrow.left.arrow.right").font(.caption2).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show the price the other way round")
                } else {
                    Text(verbatim: "—")
                }
            }
            Divider()
            SwapRow("Minimum received", help: "The swap fails instead of returning less than this.") {
                Text(model.quote.map { PolkaswapText.glance($0.minimumOutput, $0.request.output) } ?? "—")
            }
            Divider()
            PriceImpactRow(impact: model.quote?.priceImpact)
        }
    }

    private var button: some View {
        let action = model.action(balance: holdings.balance(model.input), feeBalance: holdings.balance(.xor))
        return SwapButton(title: title(of: action), isWorking: action == .quoting) {
            if action == .retry { model.requestQuote() } else { model.review() }
        }
        .disabled(action != .review && action != .retry)
        .keyboardShortcut(.defaultAction)
    }

    private func title(of action: PolkaswapModel.Action) -> String {
        switch action {
        case .enterAmount: return "Enter an amount"
        case .fixAmount: return "Check the amount"
        case .unavailablePair: return "Pair unavailable"
        case .quoting: return "Getting the best price…"
        case .retry: return "Try again"
        case .watchOnly: return "Watch-only wallet"
        case .insufficient(let symbol): return "Not enough \(symbol)"
        case .insufficientFee: return "Not enough XOR for the network fee"
        case .review: return "Swap"
        }
    }

    private func details(_ quote: PolkaswapQuote) -> some View {
        DisclosureGroup(isExpanded: $showsDetails) {
            SwapFeeRows(quote: quote, assets: model.assets).padding(.top, 10)
        } label: {
            Text("Fees and trade details").font(.callout.weight(.medium))
        }
        .card(padding: 18)
    }
}

/// How far the trade itself moves the price, with a warning when that costs a real share.
struct PriceImpactRow: View {
    let impact: Decimal?

    var body: some View {
        SwapRow("Price impact", help: "How much worse your price is because your trade moves the market.") {
            Text(impact.map(PolkaswapText.impact) ?? "—")
                .foregroundStyle(impact.map { PriceImpactLevel($0).color } ?? .primary)
        }
        if let impact, PriceImpactLevel(impact) == .severe {
            InlineMessage("This trade is large for the pool. You lose about \(PolkaswapText.impact(impact)) of its value to the price it moves.",
                          kind: .error, boxed: true)
        }
    }
}

struct SwapFeeRows: View {
    let quote: PolkaswapQuote
    let assets: [PolkaswapAsset]

    var body: some View {
        VStack(spacing: 9) {
            SwapRow("Route") { Text(PolkaswapText.route(quote, among: assets)) }
            Divider()
            SwapRow("Liquidity provider fee", help: "Already taken out of the amount you receive.") { Text(PolkaswapText.fees(quote)) }
            Divider()
            SwapRow("Network fee", help: "Paid to SORA in XOR, on top of the swap.") { Text(PolkaswapText.glance(quote.networkFee, .xor)) }
        }
    }
}

/// One side of the swap: the amount on the left, the token on the right.
private struct SwapField<Amount: View>: View {
    let title: String
    let model: PolkaswapModel
    @Binding var asset: PolkaswapAsset
    let holdings: PolkaswapHoldings
    let amount: TokenAmount?
    let showsValue: Bool
    var isFocused = false
    var useMaximum: ((TokenAmount) -> Void)?
    @ViewBuilder let field: Amount

    var body: some View {
        let balance = holdings.balance(asset)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).fontWeight(.medium)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("Balance")
                    if let balance {
                        AmountText(balance, maximumFractionDigits: balance.glanceDigits)
                    } else {
                        Text(verbatim: "—")
                    }
                }
                .accessibilityElement(children: .combine)
                if let useMaximum, let balance, !balance.isZero {
                    Button("Max") { useMaximum(balance) }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold)
                        .foregroundStyle(BrandColor.accent)
                        .help("Use the whole balance")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                field.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                PolkaswapAssetPicker(title: title, selection: $asset, assets: model.assets, balance: holdings.balance,
                                     listState: model.whitelistState) {
                    Task { await model.loadAssets(refresh: true) }
                }
            }
            if showsValue {
                Group {
                    if let (value, currency) = holdings.value(of: amount ?? .zero(decimals: asset.decimals), in: asset) {
                        FiatText(value, currency: currency, isPrivate: false)
                    } else {
                        Text(verbatim: " ").accessibilityHidden(true)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(BrandColor.accent.opacity(isFocused ? 0.55 : 0), lineWidth: 1)
        }
    }
}

/// The round button that sits on the seam between the two fields.
private struct FlipButtonStyle: ButtonStyle {
    @State private var hovers = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(BrandColor.accent)
            .frame(width: 36, height: 36)
            .background(Circle().fill(BrandColor.card))
            .overlay(Circle().fill(BrandColor.accent.opacity(configuration.isPressed ? 0.22 : (hovers ? 0.12 : 0))))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            .contentShape(Circle())
            .onHover { hovers = $0 }
    }
}
