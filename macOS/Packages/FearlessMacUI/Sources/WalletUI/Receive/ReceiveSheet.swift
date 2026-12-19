import DesignSystem
import SwiftUI
import WalletCore

/// The wallet's address on one network as a large QR code and as text.
struct ReceiveSheet: View {
    let model: ReceiveModel
    let onShowExplorer: (URL) -> Void
    let onClose: () -> Void

    @State private var copied = false
    @State private var showingAssets = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                WalletAvatar(wallet: model.wallet, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Receive").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("To \(model.wallet.name)").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).help(model.wallet.name)
                }
                Spacer()
                networkPicker
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    content
                    if model.address != nil {
                        networkNotice
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)

            Divider()
            HStack {
                if let url = model.explorerURL {
                    Button {
                        onShowExplorer(url)
                    } label: {
                        Label(model.chain?.explorer?.name ?? "Explorer", systemImage: "arrow.up.forward.square")
                    }
                    .help("Show this address in the block explorer")
                }
                if let address = model.address {
                    ShareLink(item: address) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 460)
        .frame(minHeight: 320, idealHeight: 564, maxHeight: 564)
        .task { await model.load() }
    }

    private var networkNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(BrandColor.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.warning)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Warning: \(model.warning)")
                if model.showsAssetList {
                    Button("View \(model.assetSymbols.count) supported assets") { showingAssets = true }
                        .buttonStyle(.link)
                        .font(.callout)
                        .accessibilityLabel("Supported assets")
                        .popover(isPresented: $showingAssets) {
                            ReceiveAssetList(network: model.chain?.name ?? "", symbols: model.assetSymbols)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private var networkPicker: some View {
        HStack(spacing: 6) {
            if let chain = model.chain {
                ChainIconView(name: chain.name, iconName: chain.iconName, accentHex: chain.accentHex, size: 20)
            }
            Picker("Network", selection: Binding(
                get: { model.chainID },
                set: { id in if let id { Task { await model.select(id) } } }
            )) {
                ForEach(model.chains) { chain in
                    Text(chain.isTestnet ? "\(chain.name) (testnet)" : chain.name).tag(ChainID?.some(chain.id))
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Network")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            VStack(spacing: 12) {
                CometLoader(size: 56)
                Text("Loading your address…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 330)
        case .failed(let message):
            ErrorStateView("The address could not be loaded", message: message) {
                Task { await model.load() }
            }
            .frame(minHeight: 330)
        case let .viewOnly(algorithm, address):
            VStack(spacing: 14) {
                Image(systemName: "key").font(.largeTitle).foregroundStyle(.secondary)
                Text(algorithm.title).font(.title3.weight(.semibold))
                Text(algorithm.isPostQuantum ? NexusKeyAlgorithm.localWarning :
                    "This Mac can view this account but cannot spend from it. Do not deposit funds.")
                    .foregroundStyle(BrandColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Address for comparison").font(.callout).foregroundStyle(.secondary)
                Text(algorithm.isPostQuantum ? String(address.prefix(14)) + "…" + String(address.suffix(14)) : address)
                    .font(.system(.body, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360, minHeight: 300)
        case .loaded(let address):
            QRCodeView(address)
                .frame(width: 208, height: 208)
            VStack(spacing: 8) {
                Text("Your \(model.chain?.name ?? "") address")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(AddressFormat.grouped(address))
                    .font(.system(.body, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
                    .accessibilityLabel(Text(AddressFormat.grouped(address)).speechSpellsOutCharacters())
                Button {
                    Clipboard.shared.copy(address)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy Address", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 130)
                }
                .brandProminentButton()
                .controlSize(.large)
            }
        }
    }
}

private struct ReceiveAssetList: View {
    let network: String
    let symbols: [String]

    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? symbols : symbols.filter { $0.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 12) {
            Text("\(network) assets").font(.headline).accessibilityAddTraits(.isHeader)
            TextField("Search symbols", text: $search)
                .textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                Text("No matching assets").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                              alignment: .leading, spacing: 10) {
                        ForEach(matches, id: \.self) { symbol in
                            Text(verbatim: symbol)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .frame(width: 300, height: 250)
    }
}
