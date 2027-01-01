import DesignSystem
import SwiftUI
import WalletCore

/// Details of the selected asset: balance breakdown, price, the wallet's
/// address on that network and the actions.
struct AssetInspector: View {
    let app: AppModel
    let row: AssetRow?

    var body: some View {
        if let row {
            AssetInspectorContent(app: app, row: row)
        } else {
            ContentUnavailableView("No Asset Selected", systemImage: "circle.hexagongrid", description: Text("Select an asset to see its balance, address and actions."))
        }
    }
}

private struct BitcoinInspector: View {
    let app: AppModel
    let row: AssetRow
    let wallet: Wallet

    @State private var enabled: Bool?
    @State private var approving = false
    @State private var password = ""
    @State private var biometrics = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        if !wallet.isWatchOnly, let enabled {
            InspectorSection("Wrapped SegWit (BIP49)") {
                Text("Find older Bitcoin on account 0. The indexer can link these addresses to your wallet. New payments and change still use native SegWit.")
                    .font(.callout).foregroundStyle(.secondary)
                if enabled {
                    Text("Included until the wallet locks.").font(.callout)
                    Button("Stop including older addresses") { update(nil) }.disabled(working)
                } else if approving {
                    ApprovalField(
                        password: $password, canUseBiometrics: biometrics, isWorking: working,
                        error: error, actionTitle: "Include older addresses", canSubmit: !working,
                        submitPassword: { update(.password(password)) },
                        submitBiometrics: { update(.biometrics(reason: "Include older Bitcoin addresses until lock")) }
                    )
                    Button("Cancel") { approving = false; password = ""; error = nil }.disabled(working)
                } else {
                    Button("Find older Bitcoin…") { approving = true }
                }
            }
        }
        BitcoinHistorySection(app: app, asset: row, wallet: wallet)
            .id(enabled)
            .task {
                let active = await app.services.wallets.wrappedBitcoinEnabled(for: wallet.id)
                guard !Task.isCancelled else { return }
                enabled = active
                biometrics = await app.services.vault.biometricsAvailability() == .enabled
            }
    }

    private func update(_ approval: UserApproval?) {
        guard !working, app.selectedWalletID == wallet.id else { return }
        working = true
        password = ""
        error = nil
        Task {
            defer { working = false }
            do {
                try await app.services.wallets.setWrappedBitcoin(for: wallet.id, approval: approval)
                guard app.selectedWalletID == wallet.id else { return }
                enabled = approval != nil
                approving = false
                await app.refresh()
            } catch {
                self.error = ErrorText.message(for: error)
            }
        }
    }
}

private struct AssetInspectorContent: View {
    let app: AppModel
    let row: AssetRow

    @State private var address: ReceiveModel.AddressState = .loading

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if row.asset.trust == .unverified {
                    InlineMessage("Fearless has not verified this token. Anyone can create a token with any name, so compare its address with the project’s own.", kind: .warning)
                } else if row.asset.trust == .flagged {
                    InlineMessage("This token is reported as a scam. Do not follow links or instructions that came with it.", kind: .error)
                }
                if row.id.isPortfolioOnly {
                    InlineMessage("View balances and activity here. Direct transfers are unavailable.", kind: .info)
                } else {
                    actions
                }
                balanceSection
                if row.chain.ecosystem == .bitcoin, row.id == row.chain.nativeAssetID, let wallet = app.selectedWallet {
                    BitcoinInspector(app: app, row: row, wallet: wallet)
                        .id(wallet.id)
                }
                priceSection
                if !row.id.isPortfolioOnly { addressSection }
                detailsSection
                Button("Hide This Asset") { app.hideAsset(row.id) }
                    .buttonStyle(.plain)
                    .foregroundStyle(BrandColor.accent)
                    .font(.callout)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(row.chain.id.rawValue)|\(app.selectedWalletID?.description ?? "")") {
            if !row.id.isPortfolioOnly { await loadAddress() }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AssetIconView(asset: row.asset, chain: row.chain, size: 44, showsNetworkBadge: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.asset.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(row.asset.symbol) on \(row.chain.name)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if row.chain.isTestnet {
                        StatusPill("Testnet", kind: .testnet, showsIcon: false)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                app.presentSend(assetID: row.id)
            } label: {
                Label("Send", systemImage: "arrow.up.right").frame(maxWidth: .infinity)
            }
            .brandProminentButton()
            .disabled((app.selectedWallet?.isWatchOnly ?? true) || !IrohaConnectNetwork.allowsWalletSend(on: row.chain.id))
            Button {
                app.presentReceive(chainID: row.chain.id)
            } label: {
                Label("Receive", systemImage: "arrow.down.left").frame(maxWidth: .infinity)
            }
        }
        .controlSize(.large)
    }

    private var balanceSection: some View {
        InspectorSection("Balance") {
            switch row.balance {
            case .loading:
                HStack(spacing: 8) {
                    CometLoader(size: 20)
                    Text("Loading balance…").foregroundStyle(.secondary)
                }
            case .failed(let message):
                InlineMessage(message, kind: .warning) {
                    Button("Retry") { Task { await app.refresh() } }.controlSize(.small)
                }
            case .loaded(let balance):
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        FiatText(row.fiatValue, currency: app.settings.fiat, placeholder: "No price")
                            .font(.title2.weight(.bold))
                        AmountText(balance.total, symbol: row.asset.symbol, maximumFractionDigits: min(8, row.asset.decimals))
                            .foregroundStyle(.secondary)
                    }
                    if !balance.locked.isZero {
                        BalanceSplitBar(transferable: balance.transferable, locked: balance.locked)
                    }
                    InspectorRow("Transferable") {
                        AmountText(balance.transferable, symbol: row.asset.symbol, maximumFractionDigits: min(8, row.asset.decimals))
                    }
                    InspectorRow("Locked") {
                        AmountText(balance.locked, symbol: row.asset.symbol, maximumFractionDigits: min(8, row.asset.decimals))
                    }
                    .help("Reserved, frozen or staked. It cannot be sent until it is released.")
                    InspectorRow("Total") {
                        AmountText(balance.total, symbol: row.asset.symbol, maximumFractionDigits: min(8, row.asset.decimals))
                    }
                    if balance.isCurrent {
                        Text(BalanceAge.note(balance))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        InlineMessage(BalanceAge.note(balance), kind: .warning) {
                            Button("Retry") { Task { await app.refresh() } }.controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private var priceSection: some View {
        InspectorSection("Market") {
            if let price = row.price {
                InspectorRow("Price") {
                    FiatText(price.value, currency: app.settings.fiat, isPrivate: false)
                }
                InspectorRow("24 hours") {
                    ChangeText(percent: price.change24h)
                }
            } else {
                Text(row.asset.priceID == nil ? "This asset has no price feed." : "Price not loaded.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var addressSection: some View {
        InspectorSection("Your \(row.chain.name) Address") {
            switch address {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading address…").foregroundStyle(.secondary)
                }
            case .failed(let message):
                InlineMessage(message, kind: .error) {
                    Button("Retry") { Task { await loadAddress() } }.controlSize(.small)
                }
            case let .viewOnly(key, _):
                Text(key.title).fontWeight(.semibold)
                InlineMessage(key.isPostQuantum ? NexusKeyAlgorithm.localWarning :
                    "View only. This Mac cannot spend from this account. Do not deposit funds.", kind: .warning)
            case .loaded(let value):
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        QRCodeView(value)
                            .frame(width: 104, height: 104)
                            .onTapGesture { app.presentReceive(chainID: row.chain.id) }
                            .help("Open Receive for a larger code")
                        FullAddressText(value)
                    }
                    HStack(spacing: 8) {
                        Button {
                            Clipboard.shared.copy(value)
                            app.showToast("\(row.chain.name) address copied", symbol: "doc.on.doc")
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        if let url = AddressFormat.webURL(row.chain.explorer?.accountURL(address: value)) {
                            Button {
                                app.openExplorer(url)
                            } label: {
                                Label(row.chain.explorer?.name ?? "Explorer", systemImage: "arrow.up.forward.square")
                            }
                            .help("Show this address in \(row.chain.explorer?.name ?? "the explorer")")
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var detailsSection: some View {
        InspectorSection("Details") {
            InspectorRow("Type") {
                Text(kindText)
            }
            if case .spl(let mint) = row.asset.kind {
                InspectorRow("Mint") { AddressChip(mint, head: 6, tail: 4) }
            }
            if case .jetton(let master) = row.asset.kind {
                InspectorRow("Token contract") { AddressChip(TonNetwork.mainnet.contractAddress(master), head: 6, tail: 4) }
            }
            if case .erc20(let contract) = row.asset.kind {
                InspectorRow("Contract") { AddressChip(contract, head: 6, tail: 4) }
            }
            if case .substrateAsset(let id) = row.asset.kind {
                InspectorRow("Asset ID") { Text(id).monospacedDigit() }
            }
            InspectorRow("Decimals") { Text("\(row.asset.decimals)").monospacedDigit() }
            if let deposit = row.asset.existentialDeposit, !deposit.isZero {
                InspectorRow("Minimum balance") {
                    Text(Money.token(deposit, symbol: row.asset.symbol, maximumFractionDigits: 6))
                        .monospacedDigit()
                }
                .help("An account holding less than this is removed by the network.")
            }
        }
    }

    private var kindText: String {
        switch row.asset.kind {
        case .native: return "Native token"
        case .spl: return "SPL token"
        case .jetton: return "TON token (jetton)"
        case .erc20: return "ERC-20 token"
        case .substrateAsset: return row.chain.id == .soraMainnet ? "SORA token" : "Asset Hub token"
        }
    }

    private func loadAddress() async {
        guard let wallet = app.selectedWallet else { return }
        address = .loading
        do {
            let value = try await app.services.wallets.receiveAddress(of: wallet.id, on: row.chain.id)
            guard !Task.isCancelled else { return }
            address = .resolve(value, on: row.chain.id)
        } catch {
            guard !Task.isCancelled else { return }
            address = .failed(ErrorText.message(for: error))
        }
    }
}

/// A titled group in an inspector.
struct InspectorSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 7) {
                content
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 12)
        }
    }
}

/// A label and its value on one line.
struct InspectorRow<Value: View>: View {
    let label: String
    let value: Value

    init(_ label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            value
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Transferable against locked, as two segments of one bar.
struct BalanceSplitBar: View {
    let transferable: TokenAmount
    let locked: TokenAmount

    var body: some View {
        let free = NSDecimalNumber(decimal: transferable.decimalValue).doubleValue
        let held = NSDecimalNumber(decimal: locked.decimalValue).doubleValue
        VStack(alignment: .leading, spacing: 5) {
            SegmentedShareBar(parts: [
                .init(id: "transferable", fraction: free, color: BrandColor.accent, summary: "Transferable"),
                .init(id: "locked", fraction: held, color: Color.primary.opacity(0.28), summary: "Locked")
            ], height: 6)
            HStack(spacing: 12) {
                legend(color: BrandColor.accent, text: "Transferable")
                legend(color: Color.primary.opacity(0.28), text: "Locked")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }
}
