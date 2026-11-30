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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if app.route == .main {
                    switch model.phase {
                    case .idle: pairing
                    case .connecting:
                        ProgressView("Waiting for the website…")
                        Button("Cancel") { model.disconnect() }
                    case let .review(site):
                        approval(site: site)
                    case let .connected(site, account):
                        Text("Connected website").font(.title2.bold())
                        Text(verbatim: site).font(.headline)
                        Text("Taira account").foregroundStyle(.secondary)
                        Text(verbatim: account).font(.body.monospaced()).textSelection(.enabled)
                        Button("Disconnect") { model.disconnect() }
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
        .onChange(of: model.phase) { password = "" }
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
            instructions: "Choose Iroha Connect on the website. Open its wallet link, scan the code in a browser window, or choose a saved QR image.",
            placeholder: "Iroha Connect pairing link",
            selectQR: Self.selectQR,
            connect: model.open,
            reportError: { model.failure = $0 }
        ).id(app.isUnlocked)
    }

    private func approval(site: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Share your Taira account?").font(.title2.bold())
            Text("Website reported by the connection").foregroundStyle(.secondary)
            Text(verbatim: site).font(.headline).textSelection(.enabled)
            Text("The website can read your public address and verify that this wallet controls it.")
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                if let id { Task { await app.selectWallet(id) } }
            })) {
                ForEach(app.wallets) { wallet in Text(verbatim: wallet.name).tag(Optional(wallet.id)) }
            }.disabled(model.busy)
            if app.selectedWallet?.hasRecoveryPhrase == true {
                ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                              actionTitle: "Allow Connection", canSubmit: !model.busy,
                              submitPassword: { approve(.password(password)) },
                              submitBiometrics: { approve(.biometrics(reason: "Connect your Taira account to the reviewed website")) })
                Button("Allow Connection") { approve(.password(password)) }
                    .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
            } else {
                Text("Choose a wallet created or imported with a recovery phrase.").foregroundStyle(.secondary)
            }
            Button("Decline", role: .cancel) { model.disconnect() }
        }
    }

    private func approve(_ approval: UserApproval) {
        guard let wallet = app.selectedWallet, wallet.hasRecoveryPhrase, !model.busy else { return }
        password = ""
        Task { await model.approve(walletID: wallet.id, approval: approval) }
    }

    nonisolated static func selectQR(_ values: [String]) throws -> String {
        let links = Set(values.filter {
            let scheme = $0.prefix(while: { $0 != ":" }).lowercased()
            return scheme == "iroha" || scheme == "irohaconnect" || $0.lowercased().hasPrefix("fearless://connect?")
        })
        guard !links.isEmpty else { throw QRSelectionError.missing }
        guard links.count == 1, let value = links.first else { throw QRSelectionError.multiple }
        return try IrohaPairingInput.link(value)
    }

    private enum QRSelectionError: LocalizedError {
        case missing, multiple

        var errorDescription: String? {
            switch self {
            case .missing: "No Iroha Connect code was found. Show the entire code or paste the wallet link."
            case .multiple: "Several Iroha Connect codes were found. Choose an image containing only the website’s code."
            }
        }
    }
}
