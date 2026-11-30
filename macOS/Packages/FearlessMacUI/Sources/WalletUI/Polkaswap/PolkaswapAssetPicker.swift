import SwiftUI
import WalletCore

struct PolkaswapAssetPicker: View {
    let title: String
    @Binding var selection: PolkaswapAsset
    let assets: [PolkaswapAsset]

    @State private var isOpen = false
    @State private var search = ""

    static func filtered(_ assets: [PolkaswapAsset], matching text: String) -> [PolkaswapAsset] {
        let terms = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !terms.isEmpty else { return assets }
        return assets.filter {
            $0.symbol.localizedCaseInsensitiveContains(terms) || $0.name.localizedCaseInsensitiveContains(terms)
                || $0.id.localizedCaseInsensitiveContains(terms)
        }
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button {
                search = ""
                isOpen = true
            } label: {
                HStack(spacing: 5) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: selection.symbol).fontWeight(.medium).lineLimit(1)
                        if assets.contains(where: { $0.id != selection.id && $0.symbol.caseInsensitiveCompare(selection.symbol) == .orderedSame }) {
                            Text(verbatim: selection.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(selection.name + ", " + selection.symbol + ", " + precision(selection) + ", " + selection.id)
            .help(selection.name + " · " + selection.id)
            .popover(isPresented: $isOpen) { choices }
        }
    }

    private var choices: some View {
        let filtered = Self.filtered(assets, matching: search)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            TextField("Search name, symbol or asset ID", text: $search)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if filtered.count == 1, let asset = filtered.first { select(asset) }
                }
            if filtered.isEmpty {
                ContentUnavailableView("No matching tokens", systemImage: "magnifyingglass")
            } else {
                List(filtered, id: \.id) { asset in
                    Button {
                        select(asset)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(verbatim: asset.symbol).fontWeight(.semibold)
                                    Text(verbatim: asset.name).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(precision(asset)).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(verbatim: asset.id)
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if asset.id == selection.id {
                                Image(systemName: "checkmark").accessibilityLabel("Selected")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 420, height: 340)
    }

    private func precision(_ asset: PolkaswapAsset) -> String {
        switch asset.decimals {
        case 0: "Indivisible"
        case 1: "1 decimal place"
        default: "\(asset.decimals) decimal places"
        }
    }

    private func select(_ asset: PolkaswapAsset) {
        selection = asset
        isOpen = false
    }
}
