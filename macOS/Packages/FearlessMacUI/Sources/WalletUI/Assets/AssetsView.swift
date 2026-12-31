import DesignSystem
import SwiftUI
import WalletCore

/// Every asset of the selected wallet in a sortable table, with an
/// inspector for the selected one.
struct AssetsView: View {
    @Bindable var app: AppModel

    @State private var sortOrder = [KeyPathComparator(\AssetRow.sortValue, order: .reverse)]
    @State private var ecosystem: Ecosystem?

    private var allRows: [AssetRow] {
        app.portfolio.rows(for: app.selectedWallet)
    }

    private var ecosystems: [Ecosystem] {
        let supported = app.selectedWallet?.ecosystems ?? []
        return Ecosystem.allCases.filter { supported.contains($0) }
    }

    private var rows: [AssetRow] {
        var filter = app.assetFilter
        filter.search = app.searchText
        if let ecosystem, ecosystems.contains(ecosystem) { filter.ecosystem = ecosystem }
        return filter.apply(to: allRows).sorted(using: sortOrder)
    }

    private var inspectorPresented: Binding<Bool> {
        Binding(get: { app.settings.inspectorVisible }, set: { app.settings.inspectorVisible = $0 })
    }

    var body: some View {
        let rows = rows
        let selectedRow = rows.first { $0.id == app.selectedAssetID }
        let selectionHidden = app.portfolio.catalogLoaded && app.selectedAssetID != nil && selectedRow == nil
        let visibleChains = Set(rows.map { $0.chain.id })
        let failures = app.portfolio.failedChains.filter { visibleChains.contains($0.chain.id) }
        VStack(spacing: 0) {
            filterBar(count: rows.count)
            Divider()
            ForEach(failures, id: \.chain.id) { failure in
                InlineMessage("\(failure.chain.name): \(failure.message)", kind: .warning) {
                    Button("Retry") { Task { await app.refresh() } }
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                Divider()
            }
            table(rows)
                .overlay {
                    if rows.isEmpty { emptyState }
                }
        }
        // The pane beside an inspector is measured on its own: without an explicit
        // minimum, wrapping text in a banner would inflate its minimum height.
        .frame(minWidth: 380, minHeight: 300)
        .onChange(of: ecosystems) {
            if let ecosystem, !ecosystems.contains(ecosystem) { self.ecosystem = nil }
        }
        .onChange(of: selectionHidden, initial: true) { _, hidden in
            if hidden { app.selectedAssetID = nil }
        }
        .inspector(isPresented: inspectorPresented) {
            AssetInspector(app: app, row: selectedRow)
                .inspectorColumnWidth(min: 260, ideal: 296, max: 400)
        }
    }

    private func filterBar(count: Int) -> some View {
        HStack(spacing: 12) {
            if ecosystems.count > 1 {
                let picker = Picker("Networks", selection: $ecosystem) {
                    Text("All").tag(Ecosystem?.none)
                    ForEach(ecosystems, id: \.self) { ecosystem in
                        Text(ecosystem == .substrate ? "Polkadot" : ecosystem.displayName).tag(Optional(ecosystem))
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Filter by ecosystem")
                if ecosystems.count > 2 {
                    ViewThatFits(in: .horizontal) {
                        picker.pickerStyle(.segmented).fixedSize()
                        picker.pickerStyle(.menu)
                    }
                } else {
                    picker.pickerStyle(.segmented).fixedSize()
                }
            }
            Toggle("Hide zero balances", isOn: Binding(
                get: { app.settings.hideZeroBalances },
                set: { app.settings.hideZeroBalances = $0 }
            ))
            .toggleStyle(.checkbox)
            Spacer()
            Text(count == 1 ? "1 asset" : "\(count) assets")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func table(_ rows: [AssetRow]) -> some View {
        Table(rows, selection: $app.selectedAssetID, sortOrder: $sortOrder) {
            TableColumn("Asset", value: \.sortSymbol) { row in
                HStack(spacing: 9) {
                    AssetIconView(asset: row.asset, chain: row.chain, size: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.asset.symbol).fontWeight(.semibold)
                        HStack(spacing: 4) {
                            if let note = row.trustNote {
                                Text(note).foregroundStyle(row.asset.trust == .flagged ? BrandColor.failure : BrandColor.warning)
                                    .fixedSize()
                            }
                            Text(row.asset.name).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .lineLimit(1)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(["\(row.asset.symbol), \(row.asset.name)", row.trustNote].compactMap { $0 }.joined(separator: ", "))
                .help(row.trustNote.map { "\($0): \(row.asset.name)" } ?? row.asset.name)
            }
            .width(min: 104, ideal: 124)

            TableColumn("Network", value: \.sortNetwork) { row in
                HStack(spacing: 6) {
                    ChainIconView(name: row.chain.name, iconName: row.chain.iconName, accentHex: row.chain.accentHex, size: 16)
                    Text(row.chain.name).lineLimit(1)
                    if row.chain.isTestnet {
                        StatusPill("Testnet", kind: .testnet, showsIcon: false)
                    }
                }
            }
            .width(min: 104, ideal: 148)

            TableColumn("Price", value: \.sortPrice) { row in
                FiatText(row.price?.value, currency: app.settings.fiat, isPrivate: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 66, ideal: 78, max: 130)

            TableColumn("24h", value: \.sortChange) { row in
                ChangeText(percent: row.price?.change24h)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 64, ideal: 70, max: 110)

            TableColumn("Balance", value: \.sortBalance) { row in
                BalanceCell(row: row)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 96, ideal: 116, max: 190)

            TableColumn("Value", value: \.sortValue) { row in
                FiatText(row.fiatValue, currency: app.settings.fiat)
                    .fontWeight(.medium)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 84, ideal: 94, max: 170)
        }
        .contextMenu(forSelectionType: AssetID.self) { ids in
            if let id = ids.first, let row = rows.first(where: { $0.id == id }) {
                AssetContextMenu(app: app, row: row)
            }
        } primaryAction: { ids in
            if let id = ids.first, rows.contains(where: { $0.id == id }) {
                app.selectedAssetID = id
                app.settings.inspectorVisible = true
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if allRows.isEmpty {
            LoadingStateView("Loading assets…")
                .background(Color(nsColor: .controlBackgroundColor))
        } else if !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            EmptyStateView("No Results", message: "No asset matches “\(app.searchText)”.", systemImage: "magnifyingglass") {
                Button("Clear Search") { app.searchText = "" }
            }
            .background(Color(nsColor: .controlBackgroundColor))
        } else {
            EmptyStateView("No Assets to Show", message: "Zero balances and hidden assets are filtered out. Change that in the bar above or in Settings.", systemImage: "circle.hexagongrid") {
                Button("Show Zero Balances") { app.settings.hideZeroBalances = false }
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }
}

/// The balance column: the amount, a spinner while it loads, or why it failed.
struct BalanceCell: View {
    let row: AssetRow

    var body: some View {
        switch row.balance {
        case .loading:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Loading balance")
        case .failed(let message):
            Label("Unavailable", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(BrandColor.warning)
                .help(message)
                .accessibilityLabel("Balance unavailable: \(message)")
        case .loaded(let balance):
            HStack(spacing: 4) {
                if !balance.isCurrent {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(BrandColor.warning)
                        .help(BalanceAge.note(balance))
                        .accessibilityLabel("Not updated")
                }
                AmountText(balance.total, symbol: row.asset.symbol, minimumFractionDigits: row.displayDigits.minimum, maximumFractionDigits: row.displayDigits.maximum)
            }
        }
    }
}

/// Says when a balance was read, and when it could not be read again.
enum BalanceAge {
    static func note(_ balance: AssetBalance, now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = calendar.isDate(balance.updatedAt, inSameDayAs: now)
        let time = balance.updatedAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        return balance.isCurrent ? "Updated \(time)" : "Not updated. Last known balance from \(time)."
    }
}

/// Context menu of an asset row.
struct AssetContextMenu: View {
    let app: AppModel
    let row: AssetRow

    var body: some View {
        Button("Copy \(row.chain.name) Address") {
            Task { await app.copyAddress(on: row.chain) }
        }
        .disabled(row.id.isPortfolioOnly)
        Divider()
        Button("Send \(row.asset.symbol)…") { app.presentSend(assetID: row.id) }
            .disabled((app.selectedWallet?.isWatchOnly ?? true) || row.id.isPortfolioOnly)
        Button("Receive on \(row.chain.name)…") { app.presentReceive(chainID: row.chain.id) }
            .disabled(row.id.isPortfolioOnly)
        Divider()
        Button("Show in \(row.chain.explorer?.name ?? "Explorer")") {
            Task { await app.showAccountInExplorer(on: row.chain) }
        }
        .disabled(row.chain.explorer?.accountURLTemplate == nil)
        Divider()
        Button("Hide \(row.asset.symbol) on \(row.chain.name)") { app.hideAsset(row.id) }
    }
}
