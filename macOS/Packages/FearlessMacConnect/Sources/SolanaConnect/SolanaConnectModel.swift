import FearlessWalletConnect
import Foundation
import Observation
import WalletCore

@MainActor
protocol ConnectionTransport: AnyObject {
    var onEvent: ((WalletConnectClient.Event) -> Void)? { get set }
    var sessions: [Session] { get }
    func start() async throws
    func pair(_ uri: String) async throws
    func approve(_ proposal: Session.Proposal, namespaces: [String: SessionNamespace]) async throws
    func reject(_ proposal: Session.Proposal) async throws
    func reject(_ proposal: Session.Proposal, reason: RejectionReason) async throws
    func respond(_ request: Request, result: RPCResult) async throws
    func isPending(_ request: Request) async -> Bool
    func disconnect(_ topic: String) async throws
    func forgetAll() async
}

extension SolanaConnectTransport: ConnectionTransport {}

public enum ReviewedWebsiteRequest: Equatable {
    case solana([ReviewedWebsiteOperation])
    case personalMessage(hex: String, text: String)
}

public struct ReviewedWebsiteOperation: Equatable {
    public let payload: SolanaDAppPayload
    public let review: SolanaDAppReview
}

private struct WebsiteRequestID: Hashable {
    let topic: String
    let id: Int64
}

public enum WebsitePrompt: Equatable {
    case connect(Session.Proposal, VerifyContext)
    case sign(Request, VerifyContext, AppMetadata, String, ReviewedWebsiteRequest)

    public var site: String {
        let metadata: AppMetadata
        let verification: VerifyContext
        switch self {
        case let .connect(proposal, context): (metadata, verification) = (proposal.proposer, context)
        case let .sign(_, context, peer, _, _): (metadata, verification) = (peer, context)
        }
        let url = verification.validation == .valid ? verification.origin : metadata.url
        // Show a host including any nonstandard port, never a site-controlled title or URL userinfo.
        guard let parts = URLComponents(string: url), let host = parts.url?.host(percentEncoded: true) else { return "Unknown website" }
        return host + (parts.port.map { ":\($0)" } ?? "")
    }

    public var verified: Bool {
        switch self {
        case let .connect(_, context), let .sign(_, context, _, _, _): context.validation == .valid
        }
    }
}

@Observable @MainActor
public final class SolanaConnectModel {
    public private(set) var prompts: [WebsitePrompt] = []
    public private(set) var sessions: [Session] = []
    public private(set) var presentation = 0
    public private(set) var busy = false
    public var isReviewingTransaction: Bool { !preparing.isEmpty }
    public var notice: String?
    public var failure: String?

    private var networks = WebsiteNetworks()
    private let transport: any ConnectionTransport
    private let services: WalletServices
    private var pendingLink: String?
    private var state: VaultState?
    private var epoch = 0
    private var preparing: [WebsiteRequestID: Task<Void, Never>] = [:]

    public convenience init(services: WalletServices, profile: String? = nil) {
        self.init(services: services, transport: SolanaConnectTransport(profile: profile))
    }

    init(services: WalletServices, transport: any ConnectionTransport) {
        self.transport = transport
        self.services = services
        transport.onEvent = { [weak self] event in self?.receive(event) }
    }

    public func vaultChanged(_ newState: VaultState) async {
        let previous = state
        guard previous != newState else { return }
        state = newState
        epoch += 1
        // A browser can deliver its URL before the vault publishes its initial state.
        if previous != nil {
            failure = nil
            notice = nil
        }
        if newState == .uninitialized {
            for task in preparing.values { task.cancel() }
            preparing.removeAll()
            prompts = []
            sessions = []
            if previous != nil { pendingLink = nil }
            await transport.forgetAll()
        }
        guard newState == .unlocked else { return }
        let generation = epoch
        do {
            try await startTransport()
            guard epoch == generation else { return }
            sessions = transport.sessions
            await reconcileAccounts()
            if let pendingLink {
                self.pendingLink = nil
                await pair(pendingLink)
            }
            if !prompts.isEmpty { presentation += 1 }
        } catch { if epoch == generation { failure = error.localizedDescription } }
    }

    public func open(_ input: String) async {
        presentation += 1
        do {
            guard let link = try PairingInput.link(input) else {
                failure = nil
                return
            }
            guard state == .unlocked else {
                pendingLink = link
                failure = nil
                notice = "Pairing link ready. Unlock your wallet to continue."
                return
            }
            await pair(link)
        } catch { failure = error.localizedDescription }
    }

    private func startTransport() async throws {
        let generation = epoch
        let catalog = await services.catalog.chains()
        guard state == .unlocked, generation == epoch else { throw CancellationError() }
        networks = WebsiteNetworks(catalog: catalog)
        try await transport.start()
    }

    private func pair(_ link: String) async {
        failure = nil
        notice = "Connecting to the website…"
        let generation = epoch
        do {
            try await startTransport()
            guard state == .unlocked, epoch == generation else { return }
            try await transport.pair(link)
            if prompts.isEmpty { notice = "Waiting for the website’s connection request…" }
        } catch {
            if epoch == generation { notice = nil; failure = error.localizedDescription }
        }
    }

    private func receive(_ event: WalletConnectClient.Event) {
        switch event {
        case let .sessionProposal(proposal, context):
            guard !context.isScam, context.validation != .scam, context.validation != .invalid else {
                failure = "Fearless declined a website whose identity failed verification."
                Task { try? await transport.reject(proposal) }
                return
            }
            // Negotiating methods and chains is independent of the selected account.
            // The actual grant is rebuilt with the user's chosen address on approval.
            do {
                _ = try networks.namespaces(for: proposal, addresses: [.solana: String(repeating: "1", count: 32),
                                                                      .evm: "0x" + String(repeating: "0", count: 40)])
                enqueue(.connect(proposal, context))
            } catch {
                failure = error.localizedDescription
                notice = nil
                let reason = (error as? AutoNamespacesError).map(RejectionReason.init) ?? .unsupportedChains
                Task { try? await transport.reject(proposal, reason: reason) }
            }
        case let .sessionRequest(request, context):
            do {
                guard !context.isScam, context.validation != .scam, context.validation != .invalid,
                      let session = transport.sessions.first(where: { $0.topic == request.topic && $0.expiryDate > Date() }),
                      let grant = session.namespaces[request.chainId.namespace] ?? session.namespaces[request.chainId.absoluteString],
                      grant.methods.contains(request.method),
                      let account = grant.accounts.first(where: { $0.blockchain == request.chainId })
                else { throw JSONRPCError.invalidRequest }
                switch request.chainId.namespace {
                case "eip155":
                    try receiveEthereum(request, context: context, peer: session.peer, address: account.address)
                case "solana":
                    try receiveSolana(request, context: context, peer: session.peer, address: account.address)
                default: throw JSONRPCError.methodNotFound
                }
            } catch { reject(request, error: error) }
        case let .sessionsChanged(updated): sessions = updated
        case let .sessionDeleted(topic):
            for key in preparing.keys.filter({ $0.topic == topic }) { preparing.removeValue(forKey: key)?.cancel() }
            sessions.removeAll { $0.topic == topic }
            prompts.removeAll { if case let .sign(r, _, _, _, _) = $0 { r.topic == topic } else { false } }
        case let .proposalExpired(id):
            let count = prompts.count
            prompts.removeAll { if case let .connect(p, _) = $0 { p.id == id } else { false } }
            if count != prompts.count, prompts.isEmpty {
                notice = "The website closed this request. Scan its current WalletConnect QR code to try again."
            }
        case let .requestExpired(id, topic):
            preparing.removeValue(forKey: WebsiteRequestID(topic: topic, id: id))?.cancel()
            prompts.removeAll { if case let .sign(r, _, _, _, _) = $0 { r.id == id && r.topic == topic } else { false } }
        case .sessionPinged: break
        }
    }

    private func reject(_ request: Request, error: Error) {
        let reason = (error as? JSONRPCError) ?? JSONRPCError(code: 4200, message: error.localizedDescription)
        failure = reason.message
        Task { try? await transport.respond(request, result: .error(reason)) }
    }

    private func prepare(_ transactions: [String], request: Request, context: VerifyContext,
                         peer: AppMetadata, address: String, signer: any SolanaDAppSigning) {
        let key = WebsiteRequestID(topic: request.topic, id: request.id)
        guard preparing[key] == nil else { return }
        preparing[key] = Task {
            defer { if !Task.isCancelled { preparing.removeValue(forKey: key) } }
            do {
                var operations: [ReviewedWebsiteOperation] = []
                for wire in transactions {
                    try Task.checkCancellation()
                    let payload = SolanaDAppPayload.transaction(base64: wire)
                    let review = try await signer.prepareReview(payload, address: address)
                    operations.append(.init(payload: payload, review: review))
                }
                guard await transport.isPending(request), !Task.isCancelled else { return }
                enqueue(.sign(request, context, peer, address, .solana(operations)))
            } catch {
                if !Task.isCancelled { reject(request, error: error) }
            }
        }
    }

    private func enqueue(_ prompt: WebsitePrompt) {
        if !prompts.contains(prompt) {
            prompts.append(prompt)
            if prompts.count == 1 { presentation += 1 }
        }
        failure = nil
        notice = nil
    }

    private func receiveEthereum(_ request: Request, context: VerifyContext, peer: AppMetadata, address: String) throws {
        switch request.method {
        case "eth_accounts", "eth_chainId":
            guard state == .unlocked, let id = UInt64(request.chainId.reference),
                  request.params.value.arrayValue?.isEmpty == true else { throw JSONRPCError.invalidRequest }
            let value = request.method == "eth_accounts" ? AnyCodable([address]) : AnyCodable("0x" + String(id, radix: 16))
            Task { try? await transport.respond(request, result: .response(value)) }
        case "personal_sign":
            guard let signer = services.evmDApps else { throw JSONRPCError.methodNotFound }
            guard let params = request.params.value.arrayValue, params.count == 2,
                  let message = params[0].stringValue, let requested = params[1].stringValue,
                  requested.lowercased() == address.lowercased() else { throw JSONRPCError.invalidParams }
            let text = try signer.review(message: message)
            try EthereumSignIn.validate(text, context: context, address: address, chainID: request.chainId.reference)
            let review = ReviewedWebsiteRequest.personalMessage(hex: message, text: text)
            enqueue(.sign(request, context, peer, address, review))
        default: throw JSONRPCError.methodNotFound
        }
    }

    private func receiveSolana(_ request: Request, context: VerifyContext, peer: AppMetadata, address: String) throws {
        guard [WebsiteNetworks.solanaMainnet, WebsiteNetworks.legacySolanaMainnet].contains(request.chainId.absoluteString),
              let signer = services.solanaDApps else { throw JSONRPCError.invalidRequest }
        if request.method == "solana_signMessage" {
            guard request.params.value["pubkey"]?.stringValue == address,
                  let text = request.params.value["message"]?.stringValue else { throw JSONRPCError.invalidParams }
            let payload = SolanaDAppPayload.message(base58: text)
            let operation = ReviewedWebsiteOperation(payload: payload, review: try signer.review(payload, address: address))
            enqueue(.sign(request, context, peer, address, .solana([operation])))
        } else {
            let transactions: [String]
            switch request.method {
            case "solana_signTransaction", "solana_signAndSendTransaction":
                guard let wire = request.params.value["transaction"]?.stringValue else { throw JSONRPCError.invalidParams }
                transactions = [wire]
            case "solana_signAllTransactions":
                guard let values = request.params.value["transactions"]?.arrayValue, (1...32).contains(values.count) else {
                    throw JSONRPCError.invalidParams
                }
                transactions = try values.map {
                    guard let wire = $0.stringValue else { throw JSONRPCError.invalidParams }
                    return wire
                }
            default: throw JSONRPCError.methodNotFound
            }
            prepare(transactions, request: request, context: context, peer: peer, address: address, signer: signer)
        }
    }

    public func networkName(for chain: Blockchain) -> String { networks.name(for: chain) }

    public func addresses(for wallet: Wallet) async throws -> [Ecosystem: String] {
        guard !wallet.isWatchOnly else { return [:] }
        var values = [Ecosystem: String]()
        if wallet.account(for: .solana) != nil {
            values[.solana] = try await services.wallets.address(of: wallet.id, on: .solanaMainnet)
        }
        if wallet.account(for: .evm) != nil, let chain = networks.evmChains.first {
            values[.evm] = try await services.wallets.address(of: wallet.id, on: chain.id)
        }
        return values
    }

    public func grants(for proposal: Session.Proposal, addresses: [Ecosystem: String]) throws -> [String: SessionNamespace] {
        try networks.namespaces(for: proposal, addresses: addresses)
    }

    public func approve(_ prompt: WebsitePrompt, walletID: WalletID, addresses reviewed: [Ecosystem: String], approval: UserApproval? = nil) async {
        guard prompts.first == prompt, state == .unlocked, !busy else { return }
        busy = true
        failure = nil
        defer { busy = false }
        let generation = epoch
        do {
            guard let wallet = try await services.wallets.wallets().first(where: { $0.id == walletID && !$0.isWatchOnly }),
                  try await addresses(for: wallet) == reviewed, await services.vault.state() == .unlocked,
                  generation == epoch, prompts.first == prompt else {
                throw WalletError.transferRejected("Select the wallet for this request.")
            }
            switch prompt {
            case let .connect(proposal, _):
                guard proposal.expiryDate > Date() else { throw PairingInputError.expired }
                try await transport.approve(proposal, namespaces: grants(for: proposal, addresses: reviewed))
                notice = "Website connected."
            case let .sign(request, context, _, granted, payload):
                guard let approval, reviewed[request.chainId.namespace == "eip155" ? .evm : .solana] == granted else {
                    throw JSONRPCError.invalidRequest
                }
                func requirePendingApproval() async throws {
                    guard await transport.isPending(request), await services.vault.state() == .unlocked,
                          generation == epoch, prompts.first == prompt else { throw JSONRPCError.invalidRequest }
                }
                let result: AnyCodable
                switch payload {
                case let .personalMessage(message, text):
                    guard let signer = services.evmDApps else { throw JSONRPCError.methodNotFound }
                    func validateSignIn() throws {
                        do { try EthereumSignIn.validate(text, context: context, address: granted, chainID: request.chainId.reference) }
                        catch {
                            prompts.removeAll { $0 == prompt }
                            reject(request, error: error)
                            throw error
                        }
                    }
                    try await requirePendingApproval()
                    try validateSignIn()
                    result = AnyCodable(try await signer.sign(message: message, address: granted, walletID: walletID, approval: approval))
                    try await requirePendingApproval()
                    try validateSignIn()
                case let .solana(operations):
                    guard let signer = services.solanaDApps else { throw JSONRPCError.methodNotFound }
                    var signatures: [SolanaDAppSignature] = []
                    for operation in operations {
                        try await requirePendingApproval()
                        signatures.append(try await signer.sign(operation.payload, address: granted, walletID: walletID,
                                                                approval: approval, review: operation.review))
                    }
                    try await requirePendingApproval()
                    guard let first = signatures.first else { throw JSONRPCError.invalidRequest }
                    switch request.method {
                    case "solana_signAllTransactions":
                        let wires = signatures.compactMap(\.transaction)
                        guard signatures.count == wires.count else { throw JSONRPCError.internalError }
                        result = AnyCodable(["transactions": wires])
                    case "solana_signAndSendTransaction":
                        // Once submission starts, a lost RPC or relay reply must never turn the same prompt into a retry.
                        prompts.removeAll { $0 == prompt }
                        do {
                            let transactionID = try await signer.broadcast(first)
                            result = AnyCodable(["signature": transactionID])
                            notice = "Transaction submitted to Solana."
                        } catch {
                            reject(request, error: JSONRPCError(code: -32000, message: error.localizedDescription))
                            return
                        }
                    case "solana_signTransaction", "solana_signMessage":
                        var fields = ["signature": first.signature]
                        fields["transaction"] = first.transaction
                        result = AnyCodable(fields)
                    default: throw JSONRPCError.methodNotFound
                    }
                }
                try await transport.respond(request, result: .response(result))
                if request.method != "solana_signAndSendTransaction" { notice = "Signature sent to the website." }
            }
            prompts.removeAll { $0 == prompt }
        } catch { handleResponseError(error, prompt: prompt) }
    }

    public func decline(_ prompt: WebsitePrompt) async {
        guard !busy, prompts.first == prompt else { return }
        busy = true
        defer { busy = false }
        do {
            switch prompt {
            case let .connect(proposal, _): try await transport.reject(proposal)
            case let .sign(request, _, _, _, _):
                try await transport.respond(request, result: .error(.init(code: 4001, message: "User rejected the request.")))
            }
            prompts.removeAll { $0 == prompt }
            failure = nil
            notice = "Request declined."
        } catch { handleResponseError(error, prompt: prompt) }
    }

    private func handleResponseError(_ error: Error, prompt: WebsitePrompt) {
        if case .connect = prompt, let error = error as? WalletConnectClient.ClientError,
           error == .proposalNotFound || error == .proposalExpired {
            prompts.removeAll { $0 == prompt }
            notice = nil
            failure = "This connection request is no longer active. Open a new WalletConnect QR code on the website."
        } else {
            failure = (error as? JSONRPCError)?.message ?? error.localizedDescription
        }
    }

    public func disconnect(_ topic: String) async {
        do { try await transport.disconnect(topic); sessions = transport.sessions }
        catch { failure = error.localizedDescription }
    }

    public func reconcileAccounts() async {
        guard state == .unlocked, !transport.sessions.isEmpty, let wallets = try? await services.wallets.wallets() else { return }
        var owned = [Ecosystem: Set<String>]()
        let generation = epoch
        for wallet in wallets where !wallet.isWatchOnly {
            guard let values = try? await addresses(for: wallet) else { return }
            for (family, address) in values { owned[family, default: []].insert(address) }
        }
        for session in transport.sessions {
            guard generation == epoch else { return }
            let retained = session.accounts.allSatisfy { account in
                switch account.namespace {
                case "solana": return owned[.solana]?.contains(account.address) == true
                case "eip155": return owned[.evm]?.contains(account.address) == true
                default: return false
                }
            }
            if !retained { await disconnect(session.topic) }
        }
    }
}
