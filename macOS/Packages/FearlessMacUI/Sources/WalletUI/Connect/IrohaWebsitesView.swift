import DesignSystem
import IrohaConnect
import SwiftUI
import WalletCore

struct IrohaWebsitesView: View {
    let app: AppModel
    let model: IrohaConnectModel
    @Environment(\.openWindow) private var openWindow
    @State private var password = ""
    @State private var biometric = false
    @State private var allowTransactions = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if app.route == .main {
                    switch model.phase {
                    case .idle: pairing
                    case .connecting:
                        ProgressView("Waiting for the website…")
                        Button("Cancel") { model.disconnect() }
                    case let .review(site, network):
                        approval(site: site, network: network)
                    case let .connected(site, account, network):
                        if let transaction = model.transaction {
                            transactionReview(transaction, site: site)
                        } else {
                            Text("Connected website").font(.title2.bold())
                            Text(verbatim: site).font(.headline)
                            Text("\(network.displayName) account").foregroundStyle(.secondary)
                            Text(verbatim: account).font(.body.monospaced()).textSelection(.enabled)
                            Button("Disconnect") { model.disconnect() }
                        }
                    }
                } else {
                    if model.hasPendingLink {
                        Text("Pairing link ready").font(.title2.bold())
                        Button("Cancel Pairing") { model.disconnect() }
                    } else { pairing }
                    Divider()
                    Text("Unlock Fearless or finish wallet setup to approve a website.")
                    Button("Open Fearless Wallet") { openWindow(id: FearlessScenes.mainWindowID) }
                }
                if let error = model.failure { InlineMessage(error, kind: .error) }
                else if let notice = model.notice { Text(verbatim: notice).foregroundStyle(.secondary) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 320)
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
            if app.isUnlocked { biometric = await app.services.vault.biometricsAvailability() == .enabled }
        }
    }

    private var pairing: some View {
        WebsitePairingForm(
            instructions: "On a Minamoto Mainnet or Taira Testnet website, choose Iroha Connect. Open its wallet link, scan the QR code on screen, or choose a saved QR image.",
            placeholder: "Iroha Connect pairing link",
            selectQR: IrohaPairingInput.selectQR,
            connect: model.open,
            reportError: { model.failure = $0 }
        ).id(app.isUnlocked)
    }

    private func approval(site: String, network: IrohaConnectNetwork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Share your \(network.displayName) account?").font(.title2.bold())
            Text("Website reported by the connection").foregroundStyle(.secondary)
            Text(verbatim: site).font(.headline).textSelection(.enabled)
            Text("The website can read your public address and verify that this wallet controls it.")
            if model.transactionPermissionRequested {
                Toggle("Allow this website to request \(network.displayName) transactions", isOn: $allowTransactions).disabled(model.busy)
                Text("You review and authorize each transaction in Fearless.").foregroundStyle(.secondary)
            }
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                if let id { Task { await app.selectWallet(id) } }
            })) {
                ForEach(app.wallets) { wallet in Text(verbatim: wallet.name).tag(Optional(wallet.id)) }
            }.disabled(model.busy)
            if app.selectedWallet?.hasRecoveryPhrase == true {
                ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                              actionTitle: "Allow Connection", canSubmit: !model.busy,
                              submitPassword: { approve(.password(password)) },
                              submitBiometrics: { approve(.biometrics(reason: "Connect your \(network.displayName) account to the reviewed website")) })
                Button("Allow Connection") { approve(.password(password)) }
                    .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
            } else {
                Text("Choose a wallet created or imported with a recovery phrase.").foregroundStyle(.secondary)
            }
            Button("Decline", role: .cancel) { model.disconnect() }
        }
    }

    private func transactionReview(_ tx: IrohaReviewedTransaction, site: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review \(tx.network.displayName) transaction").font(.title2.bold())
            LabeledContent("Website (self-reported)", value: site)
            LabeledContent("Account", value: tx.account)
            switch tx.operation {
            case let .swap(swap):
                LabeledContent("Send", value: swap.amountIn + (swap.inputIsBase ? " (pool base asset)" : " (pool quote asset)"))
                LabeledContent("Receive at least", value: swap.minimumOut + (swap.inputIsBase ? " (pool quote asset)" : " (pool base asset)"))
                LabeledContent("Contract", value: swap.contract)
                LabeledContent("Router code hash", value: swap.codeHash.map { String(format: "%02x", $0) }.joined())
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
            if let gas = tx.gasLimit { LabeledContent("Gas limit", value: String(gas)) }
            if tx.feeLimits.isEmpty { Text("The transaction sets no maximum fee amounts.").foregroundStyle(.secondary) }
            ForEach(tx.feeLimits, id: \.component) { limit in
                LabeledContent("\(limit.component) maximum fee", value: "\(limit.amount) · asset \(limit.assetID)")
            }
            LabeledContent("Expires", value: tx.expiry.formatted(date: .abbreviated, time: .standard))
            ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                          actionTitle: "Sign Transaction", canSubmit: !model.busy,
                          submitPassword: { sign(.password(password)) },
                          submitBiometrics: { sign(.biometrics(reason: "Sign the reviewed \(tx.network.displayName) transaction")) })
            Button("Sign Transaction") { sign(.password(password)) }
                .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
            Button("Decline", role: .cancel) { Task { await model.declineTransaction() } }.disabled(model.busy)
        }.textSelection(.enabled)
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
