import DesignSystem
import SwiftUI
import TonConnect
import WalletCore

struct TonWebsitesView: View {
    let app: AppModel
    @Bindable var model: TonWebsitesModel
    @Environment(\.openWindow) private var openWindow
    @State private var password = ""
    @State private var identity: TonWebsiteAccount?
    @State private var identityWallet: WalletID?
    @State private var biometrics = false
    @State private var identityError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if app.route == .main, let proposal = model.proposal {
                    confirmation(proposal)
                } else {
                    pairing
                    if app.route != .main {
                        Divider()
                        Text("Unlock Fearless or finish setting up a recovery-phrase wallet to connect.")
                        Button("Open Fearless Wallet") { openWindow(id: FearlessScenes.mainWindowID) }
                    } else if !model.sessions.isEmpty {
                        Divider()
                        Text("Connected websites").font(.headline)
                        ForEach(model.sessions, id: \.id) { session in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(verbatim: session.site).textSelection(.enabled)
                                    Text("TON \(session.network.displayName)").font(.caption)
                                    Text(verbatim: session.address).font(.caption.monospaced()).textSelection(.enabled)
                                }
                                Spacer()
                                Button("Disconnect") { Task { await model.disconnect(session.id) } }
                                    .disabled(model.busy)
                            }
                        }
                    }
                }
                if let message = model.failure { InlineMessage(message, kind: .error) }
                else if let message = model.notice { Text(verbatim: message).foregroundStyle(.secondary) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 360)
        .onChange(of: model.proposal?.request.clientID) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { if !app.isUnlocked { clear() } }
        .onDisappear { clear() }
    }

    private var pairing: some View {
        WebsitePairingForm(
            title: "Connect a TON website",
            instructions: "Choose Connect Wallet on the website and show its TON Connect QR code.",
            placeholder: "TON Connect link",
            selectQR: TonWebsitesModel.selectQR,
            connect: model.open,
            reportError: { model.failure = $0 }
        ).disabled(model.busy).id(app.isUnlocked)
    }

    private func confirmation(_ proposal: TonConnectProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(proposal.request.proofPayload == nil ? "Share your TON address?" : "Sign in with your TON wallet?").font(.title2.bold())
            Text(verbatim: proposal.site).font(.headline).textSelection(.enabled)
            Text(proposal.request.proofPayload == nil
                 ? "This website will receive your TON address and public key."
                 : "This website will receive your TON address and a signed proof that you control it.").foregroundStyle(.secondary)
            if let requested = proposal.request.requestedNetwork {
                LabeledContent("Network", value: requested.displayName)
            } else {
                Picker("Network", selection: Binding(get: { model.network }, set: model.selectNetwork)) {
                    ForEach(TonNetwork.allCases, id: \.self) { network in
                        Text(verbatim: network.displayName).tag(network)
                    }
                }.pickerStyle(.segmented).disabled(model.busy)
            }
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                if let id { Task { await app.selectWallet(id) } }
            })) {
                ForEach(app.wallets) { Text($0.name).tag(Optional($0.id)) }
            }.disabled(model.busy)
            if identityWallet == app.selectedWalletID, let identity {
                Text(verbatim: identity.displayAddress(on: model.network))
                    .font(.callout.monospaced()).textSelection(.enabled)
                if proposal.request.proofPayload != nil {
                    ApprovalField(password: $password, canUseBiometrics: biometrics, isWorking: model.busy, error: nil,
                                  actionTitle: "Sign in", canSubmit: !model.busy,
                                  submitPassword: { allow(.password(password)) },
                                  submitBiometrics: { allow(.biometrics(reason: "Sign in to \(proposal.site) with your TON wallet")) })
                    Button("Sign In and Connect") { allow(.password(password)) }
                        .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
                } else {
                    Button("Allow Connection") { allow(nil) }.buttonStyle(.borderedProminent).disabled(model.busy)
                }
            } else {
                Text(identityError ?? "Loading TON account…").foregroundStyle(.secondary)
            }
            Button("Decline", role: .cancel) { Task { await model.decline() } }.disabled(model.busy)
        }
        .task(id: app.selectedWalletID) {
            identity = nil
            identityWallet = nil
            identityError = nil
            guard let wallet = app.selectedWallet, wallet.hasRecoveryPhrase, let service = app.services.tonAccounts else {
                identityError = "Choose a wallet created or imported with a recovery phrase."
                return
            }
            do {
                let account = try await service.tonAccount(for: wallet.id)
                let availability = await app.services.vault.biometricsAvailability()
                guard !Task.isCancelled, app.selectedWalletID == wallet.id else { return }
                identity = account
                identityWallet = wallet.id
                biometrics = availability == .enabled
            } catch { if !Task.isCancelled { identityError = error.localizedDescription } }
        }
    }

    private func allow(_ approval: UserApproval?) {
        guard let identity, let id = identityWallet, id == app.selectedWalletID else { return }
        password = ""
        Task { await model.approve(walletID: id, account: identity, approval: approval) }
    }

    private func clear() { password = ""; identity = nil; identityWallet = nil }
}
