import DesignSystem
import SolanaConnect
import SwiftUI
import WalletCore

struct WalletConnectView: View {
    let app: AppModel
    @Bindable var model: SolanaConnectModel
    @Environment(\.openWindow) private var openWindow
    @State private var password = ""
    private struct Selection: Equatable {
        let wallet: Wallet?
        let prompt: WebsitePrompt?
        let unlocked: Bool
    }

    @State private var addresses: [Ecosystem: String] = [:]
    @State private var biometric = false
    @State private var reviewedCalldata = false
    @State private var selectedEVMNetwork: ChainID?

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
                if app.route == .main && model.isReviewingTransaction && model.prompts.isEmpty {
                    ProgressView("Checking transaction details…").controlSize(.small)
                }
                if let failure = model.failure { InlineMessage(failure, kind: .error) }
                else if let notice = model.notice { Text(notice).foregroundStyle(.secondary) }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 360)
        .task(id: Selection(wallet: app.selectedWallet, prompt: model.prompts.first, unlocked: app.isUnlocked)) {
            addresses = [:]
            selectedEVMNetwork = nil
            biometric = false
            guard app.isUnlocked, let prompt = model.prompts.first, let wallet = app.selectedWallet else { return }
            do {
                let values = try await model.addresses(for: wallet)
                guard !Task.isCancelled else { return }
                addresses = values
                if case .sign = prompt {
                    let available = await app.services.vault.biometricsAvailability()
                    guard !Task.isCancelled else { return }
                    biometric = available == .enabled
                }
            } catch { if !Task.isCancelled { model.failure = error.localizedDescription } }
        }
        .onChange(of: model.prompts.first) { password = ""; reviewedCalldata = false }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { if !app.isUnlocked { password = "" } }
        .onDisappear { password = "" }
    }

    private var pairing: some View {
        WebsitePairingForm(
            instructions: "Choose WalletConnect on the website. Open Fearless directly if offered, scan the code on your screen, or open a saved QR image.",
            placeholder: "WalletConnect pairing link",
            selectQR: PairingInput.selectQR,
            connect: model.open,
            reportError: { model.failure = $0 }
        ).id(app.isUnlocked)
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
                let options = model.selectableEVMNetworks(for: proposal, addresses: addresses)
                if !options.isEmpty {
                    Picker("Ethereum-compatible networks", selection: $selectedEVMNetwork) {
                        Text("All requested EVM networks").tag(ChainID?.none)
                        ForEach(options) { chain in Text(verbatim: chain.name).tag(Optional(chain.id)) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("walletconnect-evm-networks")
                    .disabled(model.busy)
                }
                if let grants = try? model.grants(for: proposal, addresses: addresses, evmNetwork: selectedEVMNetwork) {
                    ForEach(grants.keys.sorted(), id: \.self) { key in
                        if let grant = grants[key] {
                            let names = Set(grant.accounts.map { model.networkName(for: $0.blockchain) })
                            Text(verbatim: names.sorted().joined(separator: ", ")).font(.headline)
                            Text(verbatim: grant.accounts.first?.address ?? "").font(.callout.monospaced()).textSelection(.enabled)
                            if !grant.methods.isDisjoint(with: ["solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions"]) {
                                Text("May request approval for Solana transactions.").font(.callout)
                            }
                            if !grant.methods.isDisjoint(with: ["eth_sendTransaction", "eth_signTransaction"]) {
                                Text("May ask you to sign Ethereum-compatible transactions, including token approvals and swaps.").font(.callout)
                            }
                            if grant.methods.contains("eth_signTypedData_v4") {
                                Text("May ask you to authorize token spending through Permit2.").font(.callout)
                            }
                            if !grant.methods.isDisjoint(with: ["personal_sign", "solana_signMessage"]) {
                                Text("May request approval to sign a message.").font(.callout)
                            }
                        }
                    }
                    Button("Allow Connection") { approve(prompt, evmNetwork: selectedEVMNetwork) }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
                } else {
                    Text("Select a signing wallet that supports the website’s requested networks.").foregroundStyle(.secondary)
                }
            case let .sign(request, _, _, granted, payload):
                let willSubmit = ["solana_signAndSendTransaction", "eth_sendTransaction"].contains(request.method)
                let action = willSubmit ? "Sign and Submit" : request.method == "eth_signTypedData_v4" ? "Sign Allowance" : "Sign"
                let canSign = !model.busy && (!payload.requiresCalldataReview || reviewedCalldata)
                Text(verbatim: model.networkName(for: request.chainId)).foregroundStyle(.secondary)
                switch payload {
                case let .personalMessage(_, text):
                    review(.message(text))
                case let .ethereumTransaction(transaction, call):
                    EthereumTransactionDetails(transaction: transaction, call: call, broadcast: willSubmit)
                    if payload.requiresCalldataReview {
                        Toggle("I reviewed the undecoded contract call", isOn: $reviewedCalldata)
                    }
                case let .permit2(permit, amount):
                    EthereumPermitDetails(permit: permit, amount: amount)
                case let .solana(operations):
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
                }
                Text("Connected account: \(granted)").font(.callout.monospaced()).textSelection(.enabled)
                walletPicker
                if addresses[request.chainId.namespace == "eip155" ? .evm : .solana] == granted {
                    ApprovalField(password: $password, canUseBiometrics: biometric, isWorking: model.busy, error: nil,
                                  actionTitle: action, canSubmit: canSign,
                                  submitPassword: { approve(prompt, approval: .password(password)) },
                                  submitBiometrics: { approve(prompt, approval: .biometrics(reason: "Sign the reviewed website request")) })
                    Button(action) { approve(prompt, approval: .password(password)) }
                        .buttonStyle(.borderedProminent).disabled(password.isEmpty || !canSign)
                } else { Text("Select the wallet for the connected account to sign.").foregroundStyle(.secondary) }
            }
            Button("Decline", role: .cancel) { Task { await model.decline(prompt) } }.disabled(model.busy)
        }
    }

    @ViewBuilder private func review(_ details: SolanaDAppReview) -> some View {
        switch details {
        case let .message(text):
            Text("Sign message").font(.headline)
            Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled).padding(10)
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

    private func approve(_ prompt: WebsitePrompt, evmNetwork: ChainID? = nil, approval: UserApproval? = nil) {
        guard let wallet = app.selectedWalletID else { return }
        password = ""
        let reviewed = addresses
        Task { await model.approve(prompt, walletID: wallet, addresses: reviewed, evmNetwork: evmNetwork, approval: approval) }
    }

}
