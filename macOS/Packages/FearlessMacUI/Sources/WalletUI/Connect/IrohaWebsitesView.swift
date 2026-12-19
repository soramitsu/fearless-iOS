import DesignSystem
import IrohaConnect
import SwiftUI
import WalletCore

struct IrohaWebsitesView: View {
    let app: AppModel
    let model: IrohaConnectModel
    @State private var password = ""
    @State private var biometric = false
    @State private var allowTransactions = false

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
        .onChange(of: model.phase) {
            password = ""
            allowTransactions = false
        }
        .onChange(of: model.transaction) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { password = "" }
        .onDisappear { password = "" }
        .task(id: app.isUnlocked) {
            biometric = false
            if app.isUnlocked {
                biometric = await app.services.vault.biometricsAvailability() == .enabled
            }
        }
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
                    Text("You review and authorize each transaction in Fearless.").foregroundStyle(.secondary)
                }
            }.card()
            if app.selectedWallet?.hasRecoveryPhrase == true {
                ApprovalField(
                    password: $password,
                    canUseBiometrics: biometric,
                    isWorking: model.busy,
                    error: nil,
                    actionTitle: "Allow Connection",
                    canSubmit: !model.busy,
                    submitPassword: { approve(.password(password)) },
                    submitBiometrics: {
                        approve(
                            .biometrics(
                                reason: "Connect your \(network.displayName) account to the reviewed website"
                            )
                        )
                    }
                )
            } else {
                InlineMessage(
                    "Choose a wallet created or imported with a recovery phrase.",
                    kind: .warning,
                    boxed: true
                )
            }
            WebsiteDecisionBar(
                title: "Allow Connection", busy: model.busy,
                canApprove: app.selectedWallet?.hasRecoveryPhrase == true && !password.isEmpty,
                decline: { model.disconnect() },
                approve: { approve(.password(password)) }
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
            IrohaTransactionDetails(transaction: transaction)
            ApprovalField(
                password: $password,
                canUseBiometrics: biometric,
                isWorking: model.busy,
                error: nil,
                actionTitle: "Sign Transaction",
                canSubmit: !model.busy,
                submitPassword: { sign(.password(password)) },
                submitBiometrics: {
                    sign(
                        .biometrics(reason: "Sign the reviewed \(transaction.network.displayName) transaction")
                    )
                }
            )
            WebsiteDecisionBar(
                title: "Sign Transaction", busy: model.busy, canApprove: !password.isEmpty,
                decline: { Task { await model.declineTransaction() } },
                approve: { sign(.password(password)) }
            )
        }
    }

    private func sign(_ approval: UserApproval) {
        password = ""
        Task { await model.signTransaction(approval: approval) }
    }

    private func approve(_ approval: UserApproval) {
        guard let wallet = app.selectedWallet, wallet.hasRecoveryPhrase, !model.busy else { return }
        password = ""
        let grant = allowTransactions
        Task { await model.approve(walletID: wallet.id, approval: approval, allowTransactions: grant) }
    }
}

private struct IrohaTransactionDetails: View {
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
