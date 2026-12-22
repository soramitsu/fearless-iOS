import DesignSystem
import SwiftUI
import WalletCore

/// Why the account's next transfer was stopped, with the full hash of every
/// earlier one. It stays outside scrolling content, so that it is on the screen
/// when it appears; `acknowledge` runs once the user can really read it.
struct EarlierTransferView: View {
    let stop: EarlierTransferStop
    let chain: Chain?
    let acknowledge: @MainActor ([TransferReceipt]) -> Void
    var dismiss: (() -> Void)?

    private var notice: EarlierTransferNotice { stop.notice }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(BrandColor.warning)
                    .accessibilityHidden(true)
                Text(notice.summary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Warning: \(notice.summary)")
                Spacer(minLength: 0)
                if let dismiss {
                    Button("Dismiss", systemImage: "xmark") {
                        acknowledge(notice.receipts)
                        dismiss()
                    }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Dismiss this message")
                }
            }
            if notice.hashes.count > 3 {
                ScrollView { hashes }.frame(height: 150)
            } else {
                hashes
            }
        }
        .font(.callout)
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(BrandColor.warning.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(BrandColor.warning.opacity(0.35), lineWidth: 0.5))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("earlier-transfer")
        .onRead(stop.id) { acknowledge(notice.receipts) }
    }

    private var hashes: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notice.hashes, id: \.self) { hash in
                TransactionHashRow(hash: hash, explorerURL: AddressFormat.webURL(chain?.explorer?.transactionURL(hash: hash)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hashes of transactions that the network accepted for a website.
struct SubmittedTransfersView: View {
    let receipts: [TransferReceipt]
    let chain: (ChainID) -> Chain?
    let acknowledge: @MainActor ([TransferReceipt]) -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "paperplane.fill")
                    .foregroundStyle(BrandColor.gain)
                    .accessibilityHidden(true)
                Text(receipts.count == 1 ? "Transaction submitted" : "\(receipts.count) transactions submitted")
                Spacer(minLength: 0)
                Button("Dismiss", systemImage: "xmark") {
                    acknowledge(receipts)
                    dismiss()
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("Dismiss this message")
            }
            ForEach(receipts, id: \.self) { receipt in
                TransactionHashRow(hash: receipt.hash, explorerURL: AddressFormat.webURL(
                    chain(receipt.chainID)?.explorer?.transactionURL(hash: receipt.hash)
                ))
            }
        }
        .font(.callout)
        .card(padding: 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("submitted-transactions")
        .onRead(receipts) { acknowledge(receipts) }
    }
}

/// A transaction's full hash, to copy or to open in the explorer.
struct TransactionHashRow: View {
    let hash: String
    let explorerURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: hash)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Transaction hash")
                .accessibilityValue(hash)
            HStack(spacing: 8) {
                CopyButtonRow(title: "Copy Hash", value: hash)
                if let explorerURL {
                    Link(destination: explorerURL) { Label("Explorer", systemImage: "arrow.up.forward.square") }
                        .foregroundStyle(BrandColor.accent)
                        .help("Show the transaction in the block explorer")
                }
            }
        }
    }
}
