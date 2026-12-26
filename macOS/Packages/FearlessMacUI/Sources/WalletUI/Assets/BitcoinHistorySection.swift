import DesignSystem
import SwiftUI
import WalletCore

/// Bitcoin history for the selected wallet, with its own cursor in the asset inspector.
struct BitcoinHistorySection: View {
    let app: AppModel
    let asset: AssetRow
    let wallet: Wallet
    @State private var history: ActivityStore

    init(app: AppModel, asset: AssetRow, wallet: Wallet) {
        self.app = app
        self.asset = asset
        self.wallet = wallet
        _history = State(initialValue: ActivityStore(services: app.services, assetID: asset.id, pageSize: 8))
    }

    var body: some View {
        InspectorSection("Transaction History") {
            if history.state == .idle || history.state.isLoading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Loading transactions…").foregroundStyle(.secondary)
                }
            } else if let error = history.state.errorMessage ?? history.firstPageUnavailable[asset.chain.id] {
                InlineMessage(error, kind: .warning) {
                    Button("Retry") { Task { await history.refresh(wallet: wallet) } }
                }
            } else if history.items.isEmpty && !history.hasOlder {
                Text("No Bitcoin transactions yet.").foregroundStyle(.secondary)
            }

            ForEach(history.items) { item in
                BitcoinHistoryRow(app: app, row: ActivityRow(item: item, asset: asset.asset, chain: asset.chain))
            }

            if let error = history.olderState.errorMessage ?? history.olderPageUnavailable[asset.chain.id] {
                InlineMessage(error, kind: .warning) { EmptyView() }
            }
            if history.hasOlder {
                Button(history.olderState.isLoading ? "Loading older transactions…" : "Load Older") {
                    Task { await history.loadOlder() }
                }
                .disabled(!history.canLoadOlder)
            }
        }
        .controlSize(.small)
        .task(id: app.refreshRevision) {
            await history.refresh(wallet: wallet)
        }
    }
}

private struct BitcoinHistoryRow: View {
    let app: AppModel
    let row: ActivityRow
    @State private var showsDetails = false

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            HStack(spacing: 8) {
                ActivityTypeIcon(row: row, size: 20)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(row.typeName).fontWeight(.medium)
                        Spacer(minLength: 4)
                        ActivityAmountText(row: row)
                    }
                    HStack {
                        Text(row.item.timestamp, format: ActivityView.dateFormat(for: row.item.timestamp))
                        Spacer(minLength: 4)
                        Text(row.statusName)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show transaction details")
        .popover(isPresented: $showsDetails) {
            ActivityInspector(app: app, row: row)
                .frame(width: 320, height: 420)
        }
    }
}
