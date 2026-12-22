import DesignSystem
import SwiftUI
import WalletCore

struct PolkaswapView: View {
    @Bindable var model: PolkaswapModel
    var chain: Chain?
    let availableInput: TokenAmount?
    let openExplorer: (URL?) -> Void

    var body: some View {
        if let reason = model.unavailableReason {
            EmptyStateView("Polkaswap unavailable", message: reason, systemImage: "arrow.left.arrow.right")
        } else {
            VStack(spacing: 0) {
                if let stop = model.earlierTransfer {
                    EarlierTransferView(stop: stop, chain: chain, acknowledge: { receipts in
                        Task { await model.acknowledge(receipts) }
                    }, dismiss: model.dismissEarlierTransfer)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                }
                content
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("SORA 2", systemImage: "network")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                switch model.stage {
                case .form, .quoting: form
                case .review, .approving:
                    if let quote = model.quote { review(quote) }
                case .submitted: transaction
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .onAppear { Task { await model.loadAssets() } }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Swap tokens").font(.title2.bold())
            HStack {
                Text("\(model.assets.count) SORA tokens from the Polkaswap whitelist").foregroundStyle(.secondary)
                Spacer()
                if model.whitelistState == .loading {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading tokens")
                }
                Button("Refresh whitelist") { Task { await model.loadAssets(refresh: true) } }
                    .disabled(model.whitelistState == .loading)
            }
            .font(.callout)
            if let error = model.whitelistState.errorMessage {
                InlineMessage("Could not refresh the Polkaswap whitelist. " + error, kind: .warning)
            }
            if model.assets.count >= 2 {
                tokenForm
            } else if model.whitelistState != .loading && model.whitelistState != .idle {
                Text("At least two SORA tokens from the Polkaswap whitelist are required for a swap.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var tokenForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            PolkaswapAssetPicker(title: "You pay", selection: $model.input, assets: model.assets)
            TextField("Amount in \(model.input.symbol)", text: $model.amountText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit { model.requestQuote() }
            if !model.amountText.isEmpty, model.parsedAmount == nil {
                InlineMessage("Enter a positive amount with up to \(model.input.decimals) decimal places.", kind: .error)
            }
            if let availableInput {
                HStack(spacing: 4) {
                    Text("Available")
                    AmountText(availableInput, symbol: model.input.symbol, maximumFractionDigits: model.input.decimals)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            Divider()
            PolkaswapAssetPicker(title: "You receive", selection: $model.output,
                                 assets: model.assets.filter { $0.id != model.input.id })
        }
        .card(padding: 16)

        Picker("Slippage tolerance", selection: $model.slippageBps) {
            Text("0.1%").tag(UInt16(10))
            Text("0.5%").tag(UInt16(50))
            Text("1%").tag(UInt16(100))
        }
        .pickerStyle(.segmented)
        .help("Sets the minimum amount you will accept if the price changes.")
        if let issue = model.pairIssue {
            InlineMessage(issue, kind: .info)
        }
        if let error = model.error {
            InlineMessage(error, kind: .error)
        }
        HStack {
            Button("Get quote", action: model.requestQuote)
                .brandProminentButton()
                .disabled(model.request == nil || model.stage == .quoting)
            if model.stage == .quoting {
                ProgressView().controlSize(.small).accessibilityLabel("Getting quote")
            }
        }
    }

    @ViewBuilder private func review(_ quote: PolkaswapQuote) -> some View {
        Text("Review swap").font(.title2.bold())
        VStack(alignment: .leading, spacing: 10) {
            ReviewRow("Wallet") { Text(model.wallet.name) }
            Divider()
            ReviewRow("You pay") { amount(quote.request.amount, quote.request.input) }
            tokenIdentity(quote.request.input)
            ReviewRow("Estimated return") { amount(quote.expectedOutput, quote.request.output) }
            ReviewRow("Minimum received") { amount(quote.minimumOutput, quote.request.output) }
            tokenIdentity(quote.request.output)
            Divider()
            ReviewRow("DEX ID") { Text(verbatim: String(quote.dexID)) }
            ReviewRow("Slippage") {
                Text((Double(quote.request.slippageBps) / 10_000).formatted(.percent.precision(.fractionLength(0...2))))
            }
            ReviewRow("Estimated fee") { amount(quote.networkFee, .xor) }
        }
        .card(padding: 16)

        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 12) {
                if model.stage == .approving {
                    ProgressView("Approving swap…").controlSize(.small)
                } else if context.date >= quote.expiresAt {
                    InlineMessage("This quote has expired.", kind: .warning)
                    Button("Get a fresh quote", action: model.requestQuote)
                } else if model.wallet.isWatchOnly {
                    InlineMessage("Select a signing wallet to approve a swap. This wallet is watch-only.", kind: .info)
                } else {
                    HStack {
                        Text("Quote expires at \(quote.expiresAt.formatted(date: .omitted, time: .standard)).")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Refresh quote", action: model.requestQuote).controlSize(.small)
                    }
                    ApprovalField(
                        password: $model.password, canUseBiometrics: model.biometrics == .enabled,
                        isWorking: false, error: model.error, actionTitle: "Swap",
                        canSubmit: model.canApprove(at: context.date), submitPassword: model.approveWithPassword,
                        submitBiometrics: model.approveWithBiometrics
                    )
                    Button("Approve swap", action: model.approveWithPassword)
                        .brandProminentButton()
                        .disabled(model.password.isEmpty || !model.canApprove(at: context.date))
                }
                if model.stage != .approving {
                    Button("Edit swap", action: model.leaveReview)
                }
            }
        }
    }

    private func tokenIdentity(_ asset: PolkaswapAsset) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: asset.name).font(.caption)
            SoraAssetIDText(id: asset.id)
        }
        .foregroundStyle(.secondary)
    }

    private func amount(_ value: TokenAmount, _ asset: PolkaswapAsset) -> some View {
        let text = "\(value.formatted(maximumFractionDigits: asset.decimals)) \(asset.symbol)"
        return Text(text)
            .monospacedDigit()
            .accessibilityLabel(text)
    }

    @ViewBuilder private var transaction: some View {
        Text(progressTitle).font(.title2.bold())
        if let quote = model.quote {
            ReviewRow("You pay") { amount(quote.request.amount, quote.request.input) }
            ReviewRow("Minimum received") { amount(quote.minimumOutput, quote.request.output) }
        }
        if case let .failed(reason) = model.progress {
            InlineMessage(reason, kind: .error)
        } else if case let .outcomeUnknown(reason) = model.progress {
            InlineMessage(reason + " Check Activity before trying again.", kind: .warning)
        }
        if let hash = model.hash {
            Text(hash).font(.system(.caption, design: .monospaced))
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
        if model.isFinished {
            Button("New swap", action: model.newSwap)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var progressTitle: String {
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
