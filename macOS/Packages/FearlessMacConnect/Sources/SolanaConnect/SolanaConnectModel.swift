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
    case solana(SolanaDAppPayload, SolanaDAppReview)
    case personalMessage(hex: String, text: String)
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
    public var notice: String?
    public var failure: String?

    private var networks = WebsiteNetworks()
    private let transport: any ConnectionTransport
    private let services: WalletServices
    private var pendingLink: String?
    private var state: VaultState?
    private var epoch = 0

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
                switch (request.chainId.namespace, request.method) {
                case ("eip155", "eth_accounts"), ("eip155", "eth_chainId"):
                    guard state == .unlocked, let id = UInt64(request.chainId.reference),
                          request.params.value.arrayValue?.isEmpty == true else { throw JSONRPCError.invalidRequest }
                    let value: AnyCodable = request.method == "eth_accounts" ? AnyCodable([account.address]) : AnyCodable("0x" + String(id, radix: 16))
                    Task { try? await transport.respond(request, result: .response(value)) }
                default:
                    let review = try reviewedRequest(request, address: account.address)
                    enqueue(.sign(request, context, session.peer, account.address, review))
                }
            } catch {
                let reason = (error as? JSONRPCError) ?? JSONRPCError(code: 4200, message: error.localizedDescription)
                failure = reason.message
                Task { try? await transport.respond(request, result: .error(reason)) }
            }
        case let .sessionsChanged(updated): sessions = updated
        case let .sessionDeleted(topic):
            sessions.removeAll { $0.topic == topic }
            prompts.removeAll { if case let .sign(r, _, _, _, _) = $0 { r.topic == topic } else { false } }
        case let .proposalExpired(id):
            prompts.removeAll { if case let .connect(p, _) = $0 { p.id == id } else { false } }
        case let .requestExpired(id, topic):
            prompts.removeAll { if case let .sign(r, _, _, _, _) = $0 { r.id == id && r.topic == topic } else { false } }
        case .sessionPinged: break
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

    private func reviewedRequest(_ request: Request, address: String) throws -> ReviewedWebsiteRequest {
        if request.chainId.namespace == "eip155" {
            guard request.method == "personal_sign", let signer = services.evmDApps else { throw JSONRPCError.methodNotFound }
            guard let params = request.params.value.arrayValue, params.count == 2,
                  let message = params[0].stringValue, let requested = params[1].stringValue,
                  requested.lowercased() == address.lowercased() else { throw JSONRPCError.invalidParams }
            return .personalMessage(hex: message, text: try signer.review(message: message))
        }
        guard request.chainId.namespace == "solana", let signer = services.solanaDApps else { throw JSONRPCError.methodNotFound }
        let payload: SolanaDAppPayload
        switch request.method {
        case "solana_signMessage":
            guard request.params.value["pubkey"]?.stringValue == address,
                  let text = request.params.value["message"]?.stringValue else { throw JSONRPCError.invalidParams }
            payload = .message(base58: text)
        case "solana_signTransaction":
            guard let wire = request.params.value["transaction"]?.stringValue else { throw JSONRPCError.invalidParams }
            payload = .transaction(base64: wire)
        default: throw JSONRPCError.methodNotFound
        }
        return .solana(payload, try signer.review(payload, address: address))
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
            case let .sign(request, _, _, granted, payload):
                guard let approval, reviewed[request.chainId.namespace == "eip155" ? .evm : .solana] == granted,
                      await transport.isPending(request), epoch == generation, prompts.first == prompt else { throw JSONRPCError.invalidRequest }
                let value: AnyCodable
                switch payload {
                case let .personalMessage(message, _):
                    guard let signer = services.evmDApps else { throw JSONRPCError.methodNotFound }
                    value = AnyCodable(try await signer.sign(message: message, address: granted, walletID: walletID, approval: approval))
                case let .solana(solana, _):
                    guard let signer = services.solanaDApps else { throw JSONRPCError.methodNotFound }
                    let signed = try await signer.sign(solana, address: granted, walletID: walletID, approval: approval)
                    var result = ["signature": signed.signature]
                    result["transaction"] = signed.transaction
                    value = AnyCodable(result)
                }
                guard await transport.isPending(request), await services.vault.state() == .unlocked,
                      epoch == generation, prompts.first == prompt else { throw JSONRPCError.invalidRequest }
                try await transport.respond(request, result: .response(value))
                notice = "Signature sent to the website."
            }
            prompts.removeAll { $0 == prompt }
        } catch { failure = (error as? JSONRPCError)?.message ?? error.localizedDescription }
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
        } catch { failure = error.localizedDescription }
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
