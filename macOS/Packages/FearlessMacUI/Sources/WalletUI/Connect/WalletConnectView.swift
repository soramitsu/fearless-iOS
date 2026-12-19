import DesignSystem
import SolanaConnect
import SwiftUI
import WalletCore

struct WalletConnectView: View {
    let app: AppModel
    @Bindable var model: SolanaConnectModel
    @State private var password = ""
    private struct Selection: Equatable {
        let wallet: Wallet?
        let prompt: WebsitePrompt?
        let unlocked: Bool
    }

    @State private var loading = true
    @State private var addresses: [Ecosystem: String] = [:]
    @State private var biometric = false
    @State private var reviewedCalldata = false
    @State private var selectedEVMNetwork: ChainID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let prompt = model.prompts.first {
                confirmation(prompt)
            }
            if let failure = model.failure {
                InlineMessage(failure, kind: .error, boxed: true)
            }
        }
        .task(id: Selection(wallet: app.selectedWallet, prompt: model.prompts.first, unlocked: app.isUnlocked)) {
            loading = true
            defer {
                if !Task.isCancelled {
                    loading = false
                }
            }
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
            } catch {
                if !Task.isCancelled {
                    model.failure = error.localizedDescription
                }
            }
        }
        .onChange(of: model.prompts.first) { password = ""; reviewedCalldata = false }
        .onChange(of: app.selectedWalletID) { password = ""; reviewedCalldata = false }
        .onChange(of: app.isUnlocked) {
            if !app.isUnlocked {
                password = ""
            }
        }
        .onDisappear { password = "" }
    }

    private func confirmation(_ prompt: WebsitePrompt) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch prompt {
            case let .connect(proposal, _):
                WebsiteRequestHeader(
                    service: .walletConnect,
                    site: prompt.site,
                    title: "Connect to this website?",
                    unverified: !prompt.verified
                )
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
                let grants = try? model.grants(for: proposal, addresses: addresses, evmNetwork: selectedEVMNetwork)
                if loading {
                    ProgressView("Checking accounts…").controlSize(.small)
                } else if let grants {
                    ForEach(grants.keys.sorted(), id: \.self) { key in
                        if let grant = grants[key] {
                            let names = Set(grant.accounts.map { model.networkName(for: $0.blockchain) })
                            WebsitePermissions(
                                networks: names.sorted(), addresses: Set(grant.accounts.map(\.address)).sorted(),
                                methods: grant.methods
                            )
                        }
                    }
                } else {
                    InlineMessage(
                        "Choose a signing wallet that supports the requested networks.",
                        kind: .warning,
                        boxed: true
                    )
                }
                WebsiteDecisionBar(
                    title: "Allow Connection", busy: model.busy,
                    canApprove: !loading && grants != nil,
                    decline: { Task { await model.decline(prompt) } },
                    approve: { approve(prompt, evmNetwork: selectedEVMNetwork) }
                )
            case .sign:
                signature(prompt)
            }
        }
    }

    @ViewBuilder private func signature(_ prompt: WebsitePrompt) -> some View {
        if case let .sign(request, _, _, granted, payload) = prompt {
            let willSubmit = ["solana_signAndSendTransaction", "eth_sendTransaction"].contains(request.method)
            let signTitle = request.method == "eth_signTypedData_v4" ? "Sign Allowance" : "Sign"
            let action = willSubmit ? "Sign and Submit" : signTitle
            let canSign = !model.busy && (!payload.requiresCalldataReview || reviewedCalldata)
            WebsiteRequestHeader(
                service: .walletConnect,
                site: prompt.site,
                title: "Review signature request",
                unverified: !prompt.verified
            )
            VStack(alignment: .leading, spacing: 10) {
                Label(model.networkName(for: request.chainId), systemImage: "network").font(.headline)
                Divider()
                requestDetails(payload, method: request.method, willSubmit: willSubmit)
            }.frame(maxWidth: .infinity, alignment: .leading).card()
            Text("Connected account").font(.headline)
            WebsiteAddress(address: granted)
            walletPicker
            let matchesAccount = addresses[request.chainId.namespace == "eip155" ? .evm : .solana] == granted
            if matchesAccount {
                ApprovalField(
                    password: $password,
                    canUseBiometrics: biometric,
                    isWorking: model.busy,
                    error: nil,
                    actionTitle: action,
                    canSubmit: canSign,
                    submitPassword: { approve(prompt, approval: .password(password)) },
                    submitBiometrics: {
                        approve(prompt, approval: .biometrics(reason: "Sign the reviewed website request"))
                    }
                )
            } else if !loading {
                InlineMessage("Choose the wallet for the connected account to sign.", kind: .warning, boxed: true)
            }
            WebsiteDecisionBar(
                title: action, busy: model.busy, canApprove: matchesAccount && canSign && !password.isEmpty,
                decline: { Task { await model.decline(prompt) } },
                approve: { approve(prompt, approval: .password(password)) }
            )
        }
    }

    @ViewBuilder private func requestDetails(
        _ payload: ReviewedWebsiteRequest, method: String, willSubmit: Bool
    ) -> some View {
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
            } else if method != "solana_signMessage" {
                Text("The website can submit the signed transaction.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func review(_ details: SolanaDAppReview) -> some View {
        switch details {
        case let .message(text):
            Text("Sign message").font(.headline)
            Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled).padding(10)
                .frame(maxWidth: .infinity, alignment: .leading).background(
                    .quaternary,
                    in: RoundedRectangle(cornerRadius: 6)
                )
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
        WebsiteWalletPicker(app: app, busy: model.busy) { addresses = [:] }
    }

    private func approve(_ prompt: WebsitePrompt, evmNetwork: ChainID? = nil, approval: UserApproval? = nil) {
        guard let wallet = app.selectedWalletID else { return }
        password = ""
        let reviewed = addresses
        Task { await model.approve(
            prompt,
            walletID: wallet,
            addresses: reviewed,
            evmNetwork: evmNetwork,
            approval: approval
        ) }
    }
}

private struct WebsitePermissions: View {
    let networks: [String]
    let addresses: [String]
    let methods: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(networks.joined(separator: ", "), systemImage: "network").font(.headline)
            ForEach(addresses, id: \.self) { address in WebsiteAddress(address: address) }
            Text("This website will see your public address.")
            VStack(alignment: .leading, spacing: 7) {
                if !methods.isDisjoint(with: [
                    "solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions"
                ]) {
                    Label("May request approval for Solana transactions", systemImage: "arrow.up.right")
                }
                if !methods.isDisjoint(with: ["eth_sendTransaction", "eth_signTransaction"]) {
                    Label(
                        "May request Ethereum-compatible transactions, token approvals and swaps",
                        systemImage: "arrow.up.right"
                    )
                }
                if methods.contains("eth_signTypedData_v4") {
                    Label("May ask you to authorize token spending through Permit2", systemImage: "signature")
                }
                if !methods.isDisjoint(with: ["personal_sign", "solana_signMessage"]) {
                    Label("May ask you to sign messages", systemImage: "signature")
                }
            }.font(.callout).foregroundStyle(.secondary)
        }.card()
    }
}
