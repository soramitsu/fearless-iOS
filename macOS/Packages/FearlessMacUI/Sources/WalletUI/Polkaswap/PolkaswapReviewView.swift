import DesignSystem
import SwiftUI
import WalletCore

/// The approved figures in full, then the password or Touch ID.
struct PolkaswapReviewView: View {
    @Bindable var model: PolkaswapModel
    let quote: PolkaswapQuote
    let holdings: PolkaswapHoldings

    var body: some View {
        let request = quote.request
        SwapPanel {
            HStack(spacing: 8) {
                Button("Back", systemImage: "chevron.left", action: model.editSwap)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(model.stage == .approving)
                    .help("Back to the swap")
                Text("Confirm swap").font(.title3.bold())
                Spacer()
                PolkaswapFlower(size: 20)
            }
            VStack(alignment: .leading, spacing: 4) {
                side("You pay", request.amount, request.input)
                Image(systemName: "arrow.down").foregroundStyle(.secondary).frame(width: 40).accessibilityHidden(true)
                side("You receive about", quote.expectedOutput, request.output)
            }
            VStack(spacing: 9) {
                SwapRow("Minimum received", help: "The swap fails instead of returning less than this.") {
                    Text(PolkaswapText.exact(quote.minimumOutput, request.output))
                }
                Divider()
                SwapRow("Price") { Text(PolkaswapText.rate(quote, inverted: false)) }
                Divider()
                PriceImpactRow(impact: quote.priceImpact)
                Divider()
                SwapRow("Slippage tolerance") { Text(PolkaswapText.percent(basisPoints: request.slippageBps)) }
                Divider()
                SwapFeeRows(quote: quote, assets: model.assets)
                Divider()
                SwapRow("DEX ID") { Text(verbatim: String(quote.dexID)) }
                Divider()
                SwapRow("Wallet") { Text(model.wallet.name) }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in approval(at: context.date) }
        }
    }

    private func side(_ title: String, _ amount: TokenAmount, _ asset: PolkaswapAsset) -> some View {
        // The name on a token is only a label, so a shared symbol shows the whole asset ID.
        let isShared = asset.sharesSymbol(in: model.assets)
        return HStack(alignment: .top, spacing: 12) {
            SoraTokenIcon(assetID: asset.id, symbol: asset.symbol, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text(PolkaswapText.exact(amount, asset))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(verbatim: asset.name).font(.caption).foregroundStyle(.secondary)
                if isShared {
                    SoraAssetIDText(id: asset.id).foregroundStyle(.secondary)
                } else {
                    AddressChip(asset.id, head: 10, tail: 6).font(.caption).foregroundStyle(.secondary)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(asset.id)
                }
            }
            Spacer(minLength: 0)
            if let (value, currency) = holdings.value(of: amount, in: asset) {
                FiatText(value, currency: currency, isPrivate: false).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func approval(at time: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.stage == .approving {
                ProgressView("Approving swap…").controlSize(.small).frame(maxWidth: .infinity)
            } else if time >= quote.expiresAt || model.isQuoting {
                if let error = model.error { InlineMessage(error, kind: .error) }
                if !model.isQuoting { InlineMessage("This price has run out. Get a new one and check it.", kind: .warning) }
                SwapButton(title: model.isQuoting ? "Getting a new price…" : "Get a new price", isWorking: model.isQuoting, action: model.requestQuote)
                    .disabled(model.isQuoting)
            } else {
                ApprovalField(
                    password: $model.password, canUseBiometrics: model.biometrics == .enabled,
                    isWorking: false, error: model.error, actionTitle: "Swap",
                    canSubmit: model.canApprove(at: time), submitPassword: model.approveWithPassword,
                    submitBiometrics: model.approveWithBiometrics
                )
                SwapButton(title: "Confirm swap", action: model.approveWithPassword)
                    .disabled(model.password.isEmpty || !model.canApprove(at: time))
                Text("This price holds for \(Int(quote.expiresAt.timeIntervalSince(time).rounded(.up))) seconds.")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// After approval: the same seal as a payment, from signing to finality.
struct PolkaswapProgressView: View {
    let model: PolkaswapModel
    let openExplorer: (URL?) -> Void

    var body: some View {
        SwapPanel {
            VStack(spacing: 14) {
                SealView(stage: stage, failed: didFail, uncertain: isUnknown, size: 132)
                Text(title).font(.title3.bold())
                if let quote = model.quote {
                    HStack(spacing: 8) {
                        SoraTokenIcon(assetID: quote.request.input.id, symbol: quote.request.input.symbol, size: 22)
                        Text(PolkaswapText.glance(quote.request.amount, quote.request.input))
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("to")
                        SoraTokenIcon(assetID: quote.request.output.id, symbol: quote.request.output.symbol, size: 22)
                        Text(verbatim: quote.request.output.symbol)
                    }
                    .monospacedDigit()
                    SwapRow("Minimum received") { Text(PolkaswapText.exact(quote.minimumOutput, quote.request.output)) }
                }
                if case let .failed(reason) = model.progress {
                    InlineMessage(reason, kind: .error, boxed: true)
                } else if case let .outcomeUnknown(reason) = model.progress {
                    InlineMessage(reason + " Check Activity before trying again.", kind: .warning, boxed: true)
                }
                if let hash = model.hash { transaction(hash) }
                if model.isFinished { SwapButton(title: "New swap", action: model.newSwap) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func transaction(_ hash: String) -> some View {
        VStack(spacing: 8) {
            Text(hash)
                .font(.system(.caption, design: .monospaced))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Transaction hash")
                .accessibilityValue(hash)
                .background {
                    if let receipt = model.sentReceipt {
                        Color.clear.onRead(receipt) { Task { await model.acknowledge([receipt]) } }
                    }
                }
            HStack {
                CopyButtonRow(title: "Copy hash", value: hash)
                if let url = model.explorerURL {
                    Button("Open explorer") { openExplorer(url) }
                }
            }
        }
    }

    private var didFail: Bool { if case .failed = model.progress { true } else { false } }
    private var isUnknown: Bool { if case .outcomeUnknown = model.progress { true } else { false } }

    private var stage: SealStage {
        switch model.progress {
        case nil: .ready
        case .signed: .signed
        case .broadcast: .sent
        case .included: .accepted
        case .finalized: .finalized
        // The strokes reached stay on the seal.
        case .failed, .outcomeUnknown: model.hash == nil ? .signed : .sent
        }
    }

    private var title: String {
        switch model.progress {
        case nil: "Submitting swap…"
        case .signed: "Swap signed"
        case .broadcast: "Waiting for a block…"
        case .included: "Waiting for finality…"
        case .finalized: "Swap confirmed"
        case .failed: "Swap failed"
        case .outcomeUnknown: "Confirmation pending"
        }
    }
}
