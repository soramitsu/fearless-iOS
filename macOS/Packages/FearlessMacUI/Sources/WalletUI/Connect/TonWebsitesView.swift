import DesignSystem
import SwiftUI
import TonConnect
import WalletCore

struct TonWebsitesView: View {
    let app: AppModel
    @Bindable var model: TonWebsitesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let transaction = model.transaction {
                transactionConfirmation(transaction)
            } else if let proposal = model.proposal {
                TonConnectionReview(app: app, model: model, proposal: proposal)
                    .id(proposal.request.clientID)
            }
            if let failure = model.failure {
                InlineMessage(failure, kind: .error, boxed: true)
            }
        }
    }

    private func transactionConfirmation(_ request: TonTransactionRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WebsiteRequestHeader(service: .ton, site: request.session.site, title: "Review TON transaction")
            transferSummary(request)
            if let review = model.transferReview {
                Text("Estimated effects").font(.headline)
                ForEach(review.effects.indices, id: \.self) { index in
                    Text(verbatim: review.effects[index])
                }
                if let comment = review.comment {
                    Text("Comment (memo)").font(.headline)
                    Text(verbatim: comment).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if let hash = review.payloadHash, let boc = review.payload {
                    Text("Contract payload hash").font(.headline)
                    Text(verbatim: hash).font(.caption.monospaced()).textSelection(.enabled)
                    DisclosureGroup("Show base64 BoC") {
                        Text(verbatim: boc).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if let hash = review.stateInitHash, let boc = review.stateInit {
                    Text("Deploy contract · StateInit hash").font(.headline)
                    Text(verbatim: hash).font(.caption.monospaced()).textSelection(.enabled)
                    DisclosureGroup("Show base64 BoC") {
                        Text(verbatim: boc).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } else {
                ProgressView("Simulating TON transaction…")
            }
            WebsiteApproval(
                app: app, title: "Send Transaction", busy: model.busy, ready: model.transferReview != nil,
                declineTitle: "Decline Transaction",
                reason: "send the reviewed TON transaction for \(request.session.site)",
                decline: { Task { await model.declineTransaction() } }, approve: model.sendTransaction
            )
            .id(request.id)
        }
    }

    private func transferSummary(_ request: TonTransactionRequest) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            LabeledContent("Network", value: request.session.network.displayName)
            if let name = app.wallets.first(where: { $0.id == request.session.walletID })?.name {
                LabeledContent("Wallet", value: name)
            }
            Text("From").font(.headline)
            WebsiteAddress(address: request.session.address)
            if let review = model.transferReview {
                Text("To").font(.headline)
                WebsiteAddress(address: review.destination)
                LabeledContent("Amount", value: Self.tonAmount(review.nanoTON)).font(.headline)
                LabeledContent("Estimated fee", value: Self.tonAmount(String(review.estimatedFee)))
                LabeledContent("Bounce on failure", value: review.bounce ? "Yes" : "No")
                LabeledContent("Expires", value: Date(timeIntervalSince1970: Double(review.expires)).formatted())
            }
        }.card()
    }

    static func tonAmount(_ nanoTON: String) -> String {
        let digits = String(repeating: "0", count: max(0, 10 - nanoTON.count)) + nanoTON
        let fraction = digits.suffix(9).reversed().drop(while: { $0 == "0" })
        return String(digits.dropLast(9)) + (fraction.isEmpty ? "" : "." + String(fraction.reversed())) + " TON"
    }
}
