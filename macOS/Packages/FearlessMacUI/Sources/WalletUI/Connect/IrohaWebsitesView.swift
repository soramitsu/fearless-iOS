import DesignSystem
import IrohaConnect
import SwiftUI
import WalletCore

struct IrohaWebsitesView: View {
    let app: AppModel
    let model: IrohaConnectModel
    /// The website asked for it, and every transaction still needs its own review and approval.
    @State private var allowTransactions = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case let .review(site, network):
                approval(site: site, network: network)
            case let .connected(site, _, _):
                if let transaction = model.transaction {
                    transactionReview(transaction, site: site)
                }
            default: EmptyView()
            }
            if let failure = model.failure {
                InlineMessage(failure, kind: .error, boxed: true)
            }
        }
        .onChange(of: model.phase) { allowTransactions = true }
    }

    private func approval(site: String, network: IrohaConnectNetwork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WebsiteRequestHeader(service: .iroha, site: site, title: "Share your \(network.displayName) account?")
            VStack(alignment: .leading, spacing: 10) {
                WebsiteWalletPicker(app: app, busy: model.busy)
                Text("The website can read your public address and verify that this wallet controls it.")
                if model.transactionPermissionRequested {
                    Divider()
                    Toggle(
                        "Allow this website to request \(network.displayName) transactions",
                        isOn: $allowTransactions
                    )
                    .disabled(model.busy)
                    Text(allowTransactions
                        ? "You review and approve each transaction in Fearless."
                        : "The website only sees your address. Fearless refuses every transaction it requests.")
                        .foregroundStyle(.secondary)
                }
            }.card()
            if app.selectedWallet?.hasRecoveryPhrase != true {
                InlineMessage(
                    "Choose a wallet created or imported with a recovery phrase.",
                    kind: .warning,
                    boxed: true
                )
            }
            WebsiteApproval(
                app: app, title: "Allow Connection", busy: model.busy,
                ready: app.selectedWallet?.hasRecoveryPhrase == true,
                reason: "connect your \(network.displayName) account to the reviewed website",
                decline: { model.disconnect() }, approve: approve
            )
        }
    }

    private func transactionReview(_ transaction: IrohaReviewedTransaction, site: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WebsiteRequestHeader(
                service: .iroha,
                site: site,
                title: "Review \(transaction.network.displayName) transaction"
            )
            if model.replacesExpired {
                InlineMessage(
                    "The transaction before this one expired. The website sent this one after it. Check every detail again.",
                    kind: .warning,
                    boxed: true
                )
            }
            IrohaTransactionDetails(transaction: transaction)
            WebsiteApproval(
                app: app, title: "Sign Transaction", busy: model.busy,
                reason: "sign the reviewed \(transaction.network.displayName) transaction",
                decline: { Task { await model.declineTransaction() } },
                approve: { approval in Task { await model.signTransaction(transaction, approval: approval) } }
            )
            .id(transaction.payload)
        }
    }

    private func approve(_ approval: UserApproval) {
        guard let wallet = app.selectedWallet, wallet.hasRecoveryPhrase, !model.busy else { return }
        let grant = allowTransactions && model.transactionPermissionRequested
        Task { await model.approve(walletID: wallet.id, approval: approval, allowTransactions: grant) }
    }
}

struct IrohaTransactionDetails: View {
    let transaction: IrohaReviewedTransaction

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Signing account").font(.headline)
            WebsiteAddress(address: transaction.account)
            switch transaction.operation {
            case let .swap(swap):
                LabeledContent(
                    "Send",
                    value: swap.amountIn + (swap.inputIsBase ? " (pool base asset)" : " (pool quote asset)")
                )
                LabeledContent(
                    "Receive at least",
                    value: swap.minimumOut + (swap.inputIsBase ? " (pool quote asset)" : " (pool base asset)")
                )
                LabeledContent("Contract", value: swap.contract)
                LabeledContent(
                    "Router code hash",
                    value: swap.codeHash.map { String(format: "%02x", $0) }.joined()
                )
                LabeledContent("Call", value: "route_swap")
            case let .transfer(transfer):
                LabeledContent("Send", value: transfer.amount)
                LabeledContent("Asset", value: transfer.assetID)
                LabeledContent("Recipient", value: transfer.recipient)
                if let dataspace = transfer.dataspaceID {
                    LabeledContent("Source dataspace", value: String(dataspace))
                }
            case let .bridge(bridge):
                let destination = "TON \(bridge.destination.displayName)"
                LabeledContent("Send over the bridge", value: "\(bridge.amount) XOR")
                LabeledContent("To network", value: destination)
                Text("Recipient on \(destination)").font(.headline)
                WebsiteAddress(address: bridge.recipient)
                Text("\(transaction.network.displayName) locks this XOR, and the bridge pays it out to the recipient.")
                    .foregroundStyle(.secondary)
                LabeledContent("Bridge route revision", value: String(bridge.routeRevision))
            }
            LabeledContent("Fee payer", value: "Signing account")
            if let gas = transaction.gasLimit {
                LabeledContent("Gas limit", value: String(gas))
            }
            if transaction.feeLimits.isEmpty {
                Text("The transaction sets no maximum fee amounts.").foregroundStyle(.secondary)
            }
            ForEach(transaction.feeLimits, id: \.component) { limit in
                LabeledContent(
                    "\(limit.component) maximum fee",
                    value: "\(limit.amount) · asset \(limit.assetID)"
                )
            }
            LabeledContent("Expires", value: transaction.expiry.formatted(date: .abbreviated, time: .standard))
        }.textSelection(.enabled).card()
    }
}
