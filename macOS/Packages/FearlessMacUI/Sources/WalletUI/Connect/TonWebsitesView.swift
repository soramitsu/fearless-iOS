import DesignSystem
import SolanaConnect
import SwiftUI
import TonConnect
import WalletCore
import UniformTypeIdentifiers

struct TonWebsitesView: View {
    let app: AppModel
    @Bindable var model: TonWebsitesModel
    @Environment(\.openWindow) private var openWindow
    @State private var link = ""
    @State private var password = ""
    @State private var importing = false
    @State private var scanning = false
    @State private var scanner = WebsiteQRScanner()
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
                                    Text(verbatim: session.site)
                                    Text(verbatim: session.address).font(.caption.monospaced())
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
        .textSelection(.enabled)
        .onChange(of: model.proposal?.request.clientID) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { if !app.isUnlocked { clear() } }
        .onDisappear { clear() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case let .success(file) = result else { return }
            Task {
                do {
                    let link = try await Task.detached { try WebsiteQRInput.read(file: file, selecting: TonWebsitesModel.selectQR) }.value
                    await model.open(link)
                } catch { model.failure = error.localizedDescription }
            }
        }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect a TON website").font(.title2.bold())
            Text("Choose Connect Wallet on the website and show its TON Connect QR code.").foregroundStyle(.secondary)
            HStack {
                Button {
                    scanning = true
                    scanner.chooseWindow(decode: { try WebsiteQRInput.read(image: $0, selecting: TonWebsitesModel.selectQR) }) { result in
                        scanning = false
                        switch result {
                        case let .success(value): Task { await model.open(value) }
                        case let .failure(error): model.failure = error.localizedDescription
                        case nil: break
                        }
                    }
                } label: { Label("Scan a Window…", systemImage: "viewfinder") }.disabled(scanning)
                Button { importing = true } label: { Label("Open QR Image…", systemImage: "photo") }
            }
            HStack {
                SecureField("TON Connect link", text: $link).textFieldStyle(.roundedBorder).onSubmit(pair)
                Button("Connect", action: pair).disabled(link.isEmpty)
            }
        }.disabled(model.busy)
    }

    private func confirmation(_ proposal: TonConnectProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(proposal.request.proofPayload == nil ? "Share your TON address?" : "Sign in with your TON wallet?").font(.title2.bold())
            Text(verbatim: proposal.site).font(.headline)
            Text(proposal.request.proofPayload == nil
                 ? "This website will receive your TON mainnet address and public key."
                 : "This website will receive your TON mainnet address and a signed proof that you control it.").foregroundStyle(.secondary)
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                if let id { Task { await app.selectWallet(id) } }
            })) {
                ForEach(app.wallets) { Text($0.name).tag(Optional($0.id)) }
            }.disabled(model.busy)
            if identityWallet == app.selectedWalletID, let identity {
                Text(verbatim: identity.displayAddress).font(.callout.monospaced())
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

    private func pair() {
        let value = link
        link = ""
        Task { await model.open(value) }
    }

    private func allow(_ approval: UserApproval?) {
        guard let identity, let id = identityWallet, id == app.selectedWalletID else { return }
        password = ""
        Task { await model.approve(walletID: id, account: identity, approval: approval) }
    }

    private func clear() { password = ""; link = ""; identity = nil; identityWallet = nil; scanner.cancel() }
}
