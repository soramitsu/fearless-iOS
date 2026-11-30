import DesignSystem
import SolanaConnect
import SwiftUI
import UniformTypeIdentifiers
import WalletCore

struct SolanaWebsitesView: View {
    let app: AppModel
    @Bindable var model: SolanaConnectModel
    @Environment(\.openWindow) private var openWindow
    @State private var link = ""
    @State private var password = ""
    @State private var importing = false
    @State private var scanning = false
    @State private var scanner = WebsiteQRScanner()
    @State private var address: String?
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
                        Text("Unlock Fearless or finish setting up a Solana wallet to approve a website.")
                        Button("Open Fearless Wallet") { openWindow(id: FearlessScenes.mainWindowID) }
                    } else if !model.sessions.isEmpty { websites }
                }
                if app.route == .main && model.isReviewingTransaction && model.prompts.isEmpty {
                    ProgressView("Checking transaction details on Solana…").controlSize(.small)
                }
                if let failure = model.failure { InlineMessage(failure, kind: .error) }
                else if let notice = model.notice { Text(notice).foregroundStyle(.secondary) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 360)
        .textSelection(.enabled)
        .task(id: app.selectedWalletID) {
            address = nil
            guard let wallet = app.selectedWallet, !wallet.isWatchOnly, wallet.account(for: .solana) != nil else { return }
            let value = try? await app.services.wallets.address(of: wallet.id, on: .solanaMainnet)
            if !Task.isCancelled { address = value; biometric = await app.services.vault.biometricsAvailability() == .enabled }
        }
        .onChange(of: model.prompts.first) { password = "" }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { if !app.isUnlocked { clear() } }
        .onDisappear { clear() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case let .success(file) = result else { return }
            Task {
                do { let uri = try await Task.detached { try PairingInput.qr(file: file) }.value; await model.open(uri) }
                catch { model.failure = error.localizedDescription }
            }
        }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect a website").font(.title2.bold())
            Text("On the website, choose Connect Wallet, then WalletConnect. Scan its QR code or paste its pairing link.").foregroundStyle(.secondary)
            HStack {
                Button {
                    scanning = true
                    scanner.chooseWindow { result in
                        scanning = false
                        switch result {
                        case let .success(uri): Task { await model.open(uri) }
                        case let .failure(error): model.failure = error.localizedDescription
                        case nil: break
                        }
                    }
                } label: { Label("Scan a Window…", systemImage: "viewfinder") }.disabled(scanning)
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
            Text("Solana Mainnet").foregroundStyle(.secondary)
            switch prompt {
            case .connect:
                Text("Share this account address with the website? Each signature requires your approval.")
                walletPicker
                Button("Allow Connection") { approve(prompt) }
                    .buttonStyle(.borderedProminent).disabled(address == nil || model.busy)
            case let .sign(request, _, _, granted, operations):
                let willSubmit = request.method == "solana_signAndSendTransaction"
                let action = willSubmit ? "Sign and Submit" : "Sign"
                ForEach(operations.indices, id: \.self) { index in
                    if operations.count > 1 {
                        Divider()
                        Text("Transaction \(index + 1) of \(operations.count)").font(.headline)
                    }
                    review(operations[index].review)
                }
                if willSubmit {
                    Text("Fearless will submit this transaction to Solana when you approve.").foregroundStyle(.secondary)
                } else if request.method != "solana_signMessage" {
                    Text("The website can submit the signed transaction.").foregroundStyle(.secondary)
                }
                Text("Connected account: \(granted)").font(.callout.monospaced())
                walletPicker
                if address == granted {
                    ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                                  actionTitle: action, canSubmit: !model.busy,
                                  submitPassword: { approve(prompt, approval: .password(password)) },
                                  submitBiometrics: { approve(prompt, approval: .biometrics(reason: "Sign the reviewed Solana website request")) })
                    Button(action) { approve(prompt, approval: .password(password)) }
                        .buttonStyle(.borderedProminent).disabled(password.isEmpty || model.busy)
                } else { Text("Select the wallet for the connected account to sign.").foregroundStyle(.secondary) }
            }
            Button("Decline", role: .cancel) { Task { await model.decline(prompt) } }.disabled(model.busy)
        }
    }

    @ViewBuilder private func review(_ details: SolanaDAppReview) -> some View {
        switch details {
        case let .message(text):
            Text("Sign message").font(.headline)
            Text(verbatim: text).font(.body.monospaced()).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        case let .transfer(recipient, lamports):
            Text("Authorize SOL transfer").font(.headline)
            Text("Amount: \(sol(lamports)) SOL")
            Text("Recipient: \(recipient)").font(.body.monospaced())
            Text("Your account pays the network fee.").foregroundStyle(.secondary)
        case let .swap(swap):
            Text("Swap through \(swap.venue)").font(.headline)
            token("Maximum spend", amount: swap.maximumInput, mint: swap.inputMint)
            token("Minimum received", amount: swap.minimumOutput, mint: swap.outputMint)
            if swap.platformFeeBasisPoints > 0 {
                let side = swap.platformFeeMint == swap.inputMint ? "input" : "output"
                Text("Swap fee: \(swap.platformFeeBasisPoints) bps of the \(side) amount, included above")
            }
            Text("Network fee: \(sol(swap.networkFeeLamports)) SOL")
            if swap.additionalRentLamports > 0 {
                Text("Account rent deposit up to \(sol(swap.additionalRentLamports)) SOL")
            }
        }
    }

    private func token(_ label: String, amount: String, mint: String) -> some View {
        let symbol: String
        switch mint {
        case "So11111111111111111111111111111111111111112": symbol = "WSOL (wrapped SOL)"
        case "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v": symbol = "USDC"
        default: symbol = "tokens"
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(label): \(amount) \(symbol)")
            Text(verbatim: mint).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
    }

    private func sol(_ lamports: UInt64) -> String {
        TokenAmount(units: String(lamports), decimals: 9)?.plainString ?? String(lamports)
    }

    private var walletPicker: some View {
        VStack(alignment: .leading) {
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                guard let id, id != app.selectedWalletID else { return }
                address = nil
                Task { await app.selectWallet(id) }
            })) {
                ForEach(app.wallets) { wallet in Text(wallet.name).tag(Optional(wallet.id)) }
            }
            Text(verbatim: address ?? "Select a wallet with a Solana signing account.").font(.callout.monospaced())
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
                        Text(verbatim: session.accounts.first?.address ?? "").font(.caption.monospaced())
                    }
                    Spacer()
                    Button("Disconnect") { Task { await model.disconnect(session.topic) } }
                }
            }
        }
    }

    private func approve(_ prompt: WebsitePrompt, approval: UserApproval? = nil) {
        guard let wallet = app.selectedWalletID, let address else { return }
        password = ""
        Task { await model.approve(prompt, walletID: wallet, address: address, approval: approval) }
    }

    private func pair() {
        guard !link.isEmpty else { return }
        let uri = link
        link = ""
        Task { await model.open(uri) }
    }

    private func clear() { password = ""; link = ""; scanner.cancel() }
}
