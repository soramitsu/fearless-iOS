import DesignSystem
import SwiftUI
import WalletCore

/// The token pill of a swap field and the list it opens.
struct PolkaswapAssetPicker: View {
    let title: String
    @Binding var selection: PolkaswapAsset
    let assets: [PolkaswapAsset]
    var balance: @MainActor (PolkaswapAsset) -> TokenAmount? = { _ in nil }
    var listState = LoadState.loaded
    /// Asks Polkaswap for its current list of approved tokens.
    var refreshList: () -> Void = {}

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 7) {
                SoraTokenIcon(assetID: selection.id, symbol: selection.symbol, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: selection.symbol).font(.title3.weight(.semibold)).lineLimit(1)
                    if selection.sharesSymbol(in: assets) {
                        Text(verbatim: AddressFormat.truncated(selection.id, head: 6, tail: 6))
                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .fixedSize()
            .padding(.leading, 6)
            .padding(.trailing, 11)
            .padding(.vertical, 5)
            .background(BrandColor.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue([selection.name, selection.symbol, selection.precisionText, selection.id].joined(separator: ", "))
        .help("\(selection.name) · \(selection.id)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            PolkaswapTokenList(selection: selection, assets: assets, balance: balance, listState: listState, refreshList: refreshList) {
                selection = $0
                isOpen = false
            }
        }
    }
}

extension PolkaswapAsset {
    /// Two listed tokens can carry the same symbol; only the asset ID tells them apart.
    func sharesSymbol(in assets: [PolkaswapAsset]) -> Bool {
        assets.contains { $0.id != id && $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame }
    }

    var precisionText: String {
        switch decimals {
        case 0: "Indivisible"
        case 1: "1 decimal place"
        default: "\(decimals) decimal places"
        }
    }
}

/// Every token Polkaswap approves, with a search field and what the wallet holds.
struct PolkaswapTokenList: View {
    let selection: PolkaswapAsset
    let assets: [PolkaswapAsset]
    var balance: @MainActor (PolkaswapAsset) -> TokenAmount? = { _ in nil }
    var listState = LoadState.loaded
    var refreshList: () -> Void = {}
    let select: (PolkaswapAsset) -> Void

    @State private var search = ""
    @FocusState private var searchFocused: Bool

    static func filtered(_ assets: [PolkaswapAsset], matching text: String) -> [PolkaswapAsset] {
        let terms = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !terms.isEmpty else { return assets }
        return assets.filter {
            $0.symbol.localizedCaseInsensitiveContains(terms) || $0.name.localizedCaseInsensitiveContains(terms)
                || $0.id.localizedCaseInsensitiveContains(terms)
        }
    }

    /// Tokens the wallet holds first, then SORA's own three, then the rest in their given order.
    static func ordered(_ assets: [PolkaswapAsset], isHeld: (PolkaswapAsset) -> Bool) -> [PolkaswapAsset] {
        let own = PolkaswapAsset.builtIns.map(\.id)
        let held = assets.filter(isHeld)
        let heldIDs = Set(held.map(\.id))
        let rest = assets.filter { !heldIDs.contains($0.id) }
        func ownFirst(_ list: [PolkaswapAsset]) -> [PolkaswapAsset] {
            own.compactMap { id in list.first { $0.id == id } } + list.filter { !own.contains($0.id) }
        }
        return ownFirst(held) + ownFirst(rest)
    }

    /// What Return picks: the only match, or the only token with exactly that symbol.
    static func best(_ matches: [PolkaswapAsset], for text: String) -> PolkaswapAsset? {
        if matches.count == 1 { return matches.first }
        let symbol = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let exact = matches.filter { $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame }
        return exact.count == 1 ? exact.first : nil
    }

    var body: some View {
        let matches = Self.ordered(Self.filtered(assets, matching: search)) { balance($0).map { !$0.isZero } ?? false }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Select a token").font(.headline)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search name, symbol or asset ID", text: $search)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { if let asset = Self.best(matches, for: search) { select(asset) } }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: Capsule())
            if matches.isEmpty {
                ContentUnavailableView("No matching tokens", systemImage: "magnifyingglass")
                    .frame(maxHeight: .infinity)
            } else {
                List(matches, id: \.id) { asset in
                    Button { select(asset) } label: { row(asset) }
                        .buttonStyle(.plain)
                        .help(asset.id)
                        .contextMenu { Button("Copy asset ID") { Clipboard.shared.copy(asset.id) } }
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            footer(matches.count)
        }
        .padding(14)
        .frame(width: 380, height: 460)
        .onAppear { searchFocused = true }
    }

    private func footer(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            if let error = listState.errorMessage { InlineMessage(error, kind: .warning) }
            HStack(spacing: 8) {
                Text(count == 1 ? "1 token" : "\(count) tokens").foregroundStyle(.secondary)
                Spacer()
                if listState == .loading { ProgressView().controlSize(.small).accessibilityHidden(true) }
                Button("Refresh whitelist", action: refreshList)
                    .buttonStyle(.link)
                    .disabled(listState == .loading)
                    .help("Load the tokens Polkaswap currently approves")
            }
            .font(.callout)
        }
    }

    private func row(_ asset: PolkaswapAsset) -> some View {
        HStack(spacing: 10) {
            SoraTokenIcon(assetID: asset.id, symbol: asset.symbol, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: asset.symbol).fontWeight(.semibold)
                Text(verbatim: asset.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if asset.sharesSymbol(in: assets) {
                    Text(verbatim: asset.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if asset.decimals == 0 {
                Text(asset.precisionText).font(.caption).foregroundStyle(.secondary)
            }
            if let held = balance(asset), !held.isZero {
                AmountText(held, maximumFractionDigits: held.glanceDigits)
            }
            if asset.id == selection.id {
                Image(systemName: "checkmark").foregroundStyle(BrandColor.accent).accessibilityLabel("Selected")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
