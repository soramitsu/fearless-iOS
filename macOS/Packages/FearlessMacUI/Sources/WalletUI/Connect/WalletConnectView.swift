import DesignSystem
import FearlessWalletConnect
import SolanaConnect
import SwiftUI
import UniformTypeIdentifiers
import WalletCore

struct WalletConnectView: View {
    let app: AppModel
    @Bindable var model: SolanaConnectModel
    @Environment(\.openWindow) private var openWindow
    @State private var link = ""
    @State private var password = ""
    @State private var importing = false
    @State private var scanning = false
    @State private var scanner = WebsiteQRScanner()
    private struct Selection: Equatable {
        let wallet: Wallet?
        let prompt: WebsitePrompt?
        let unlocked: Bool
    }

    @State private var addresses: [Ecosystem: String] = [:]
    @State private var biometric = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if app.route == .main, let prompt = model.prompts.first {
                    confirmation(prompt)
                } else {
                    pairing
                    if app.route != .main {
                        Divider()
                        Text("Unlock Fearless or finish setting up your wallet to approve a website.")
                        Button("Open Fearless Wallet") { openWindow(id: FearlessScenes.mainWindowID) }
                    } else if !model.sessions.isEmpty { websites }
                }
                if let failure = model.failure { InlineMessage(failure, kind: .error) }
                else if let notice = model.notice { Text(notice).foregroundStyle(.secondary) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 360)
        .task(id: Selection(wallet: app.selectedWallet, prompt: model.prompts.first, unlocked: app.isUnlocked)) {
            addresses = [:]
            guard app.isUnlocked, model.prompts.first != nil, let wallet = app.selectedWallet else { return }
            do {
                let values = try await model.addresses(for: wallet)
                let available = await app.services.vault.biometricsAvailability()
                guard !Task.isCancelled else { return }
                addresses = values
                biometric = available == .enabled
            } catch { if !Task.isCancelled { model.failure = error.localizedDescription } }
        }
        .onChange(of: model.prompts.first) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { if !app.isUnlocked { clear() } }
        .onDisappear { clear() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            Task {
                do {
                    let file = try result.get()
                    let uri = try await Task.detached { try PairingInput.qr(file: file) }.value
                    await model.open(uri)
                } catch CocoaError.userCancelled { return }
                catch { model.failure = error.localizedDescription }
            }
        }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect a website").font(.title2.bold())
            Text("Choose WalletConnect on the website. Open Fearless directly if offered, scan the code on your screen, or open a saved QR image.").foregroundStyle(.secondary)
            HStack {
                Button {
                    scanning = true
                    scanner.chooseSource { result in
                        scanning = false
                        switch result {
                        case let .success(uri): Task { await model.open(uri) }
                        case let .failure(error): model.failure = error.localizedDescription
                        case nil: break
                        }
                    }
                } label: { Label("Scan Screen…", systemImage: "viewfinder") }.disabled(scanning)
                Button { importing = true } label: { Label("Open QR Image…", systemImage: "photo") }
            }
            HStack {
                SecureField("WalletConnect pairing link", text: $link).textFieldStyle(.roundedBorder).onSubmit(pair)
                Button("Connect", action: pair).disabled(link.isEmpty)
            }
        }
    }

    @ViewBuilder private func confirmation(_ prompt: WebsitePrompt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Website request").font(.title2.bold())
            Text(verbatim: prompt.site).font(.headline)
            if !prompt.verified { Label("Website domain unverified", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            switch prompt {
            case let .connect(proposal, _):
                Text("Choose the wallet to share with this website.")
                walletPicker
                if let grants = try? model.grants(for: proposal, addresses: addresses) {
                    ForEach(grants.keys.sorted(), id: \.self) { key in
                        if let grant = grants[key] {
                            let names = Set(grant.accounts.map { model.networkName(for: $0.blockchain) })
                            Text(verbatim: names.sorted().joined(separator: ", ")).font(.headline)
                            Text(verbatim: grant.accounts.first?.address ?? "").font(.callout.monospaced()).textSelection(.enabled)
                            if grant.methods.contains("solana_signTransaction") {
                                Text("May request approval for a SOL transfer.").font(.callout)
                            }
                            if !grant.methods.isDisjoint(with: ["personal_sign", "solana_signMessage"]) {
                                Text("May request approval to sign a message.").font(.callout)
                            }
                        }
                    }
                    Button("Allow Connection") { approve(prompt) }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
                } else {
                    Text("Select a signing wallet that supports the website’s requested networks.").foregroundStyle(.secondary)
                }
            case let .sign(request, _, _, granted, review):
                Text(verbatim: model.networkName(for: request.chainId)).foregroundStyle(.secondary)
                switch review {
                case let .personalMessage(_, text), let .solana(_, .message(text)):
                    Text("Sign message").font(.headline)
                    Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                case let .solana(_, .transfer(recipient, lamports)):
                    Text("Authorize SOL transfer").font(.headline)
                    Text("Amount: \(TokenAmount(units: String(lamports), decimals: 9)?.plainString ?? String(lamports)) SOL")
                    Text("Recipient: \(recipient)").font(.body.monospaced())
                    Text("The website can submit this signed transfer. Your account pays the network fee.").foregroundStyle(.secondary)
                }
                Text("Connected account: \(granted)").font(.callout.monospaced()).textSelection(.enabled)
                walletPicker
                if addresses[request.chainId.namespace == "eip155" ? .evm : .solana] == granted {
                    ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                                  actionTitle: "Sign", canSubmit: !model.busy,
                                  submitPassword: { approve(prompt, approval: .password(password)) },
                                  submitBiometrics: { approve(prompt, approval: .biometrics(reason: "Sign the reviewed website request")) })
                    Button("Sign") { approve(prompt, approval: .password(password)) }
                        .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
                } else { Text("Select the wallet for the connected account to sign.").foregroundStyle(.secondary) }
            }
            Button("Decline", role: .cancel) { Task { await model.decline(prompt) } }.disabled(model.busy)
        }
    }

    private var walletPicker: some View {
        VStack(alignment: .leading) {
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                guard let id, id != app.selectedWalletID else { return }
                addresses = [:]
                Task { await app.selectWallet(id) }
            })) {
                ForEach(app.wallets) { wallet in Text(wallet.name).tag(Optional(wallet.id)) }
            }
        }
    }

    private var websites: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("Connected websites").font(.headline)
            ForEach(model.sessions, id: \.topic) { session in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: URL(string: session.peer.url)?.host(percentEncoded: true) ?? "Unknown website")
                        ForEach(Array(Set(session.accounts.map(\.address))).sorted(), id: \.self) { address in
                            Text(verbatim: address).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Button("Disconnect") { Task { await model.disconnect(session.topic) } }
                }
            }
        }
    }

    private func approve(_ prompt: WebsitePrompt, approval: UserApproval? = nil) {
        guard let wallet = app.selectedWalletID else { return }
        password = ""
        let reviewed = addresses
        Task { await model.approve(prompt, walletID: wallet, addresses: reviewed, approval: approval) }
    }

    private func pair() {
        guard !link.isEmpty else { return }
        let uri = link
        link = ""
        Task { await model.open(uri) }
    }

    private func clear() { password = ""; link = ""; scanner.cancel() }
}
