import DesignSystem
import SwiftUI
import TonConnect
import WalletCore

struct TonWebsitesView: View {
    let app: AppModel
    @Bindable var model: TonWebsitesModel
    @State private var password = ""
    @State private var biometrics = false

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
        .onChange(of: model.transaction?.id) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) {
            if !app.isUnlocked {
                password = ""
            }
        }
        .onDisappear { password = "" }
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
                ApprovalField(
                    password: $password,
                    canUseBiometrics: biometrics,
                    isWorking: model.busy,
                    error: nil,
                    actionTitle: "Send transaction",
                    canSubmit: !model.busy,
                    submitPassword: { send(.password(password)) },
                    submitBiometrics: {
                        let reason = "Send the reviewed TON transaction for " + request.session.site
                        send(.biometrics(reason: reason))
                    }
                )
            } else {
                ProgressView("Simulating TON transaction…")
            }
            WebsiteDecisionBar(
                title: "Send Transaction", busy: model.busy,
                canApprove: model.transferReview != nil && !password.isEmpty,
                declineTitle: "Decline Transaction",
                decline: { Task { await model.declineTransaction() } },
                approve: { send(.password(password)) }
            )
        }
        .task(id: request.id) { biometrics = await app.services.vault.biometricsAvailability() == .enabled }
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

    private func send(_ approval: UserApproval) {
        password = ""
        model.sendTransaction(approval)
    }
}
