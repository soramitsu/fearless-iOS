import Combine
import FearlessWalletConnect
import Foundation

/// The Mac wallet's side of WalletConnect. A session's approved CAIP-10 accounts
/// stay with its topic in the client's persistent store.
@MainActor
public final class SolanaConnectTransport {
    public static let mainnet = "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp"
    public static let legacyMainnet = "solana:4sGjMW1sUnHzSxGspuhpqLDx6wiyjNtZ"
    public var onEvent: ((WalletConnectClient.Event) -> Void)?
    public var sessions: [Session] { client.currentSessions }

    private let client: WalletConnectClient
    private let hasProjectID: Bool
    private var subscription: AnyCancellable?
    private var startup: Task<Void, Error>?

    public convenience init(profile: String? = nil) {
        let configured = Bundle.main.object(forInfoDictionaryKey: "FearlessWalletConnectProjectID") as? String ?? ""
        let suffix = profile.map { ".profile.\($0)" } ?? ""
        let metadata = AppMetadata(
            name: "Fearless Wallet",
            description: "Native Solana wallet for Mac",
            url: "https://fearlesswallet.io",
            icons: ["https://raw.githubusercontent.com/soramitsu/fearless-iOS/master/remote-config/production/icons/FW%20icon%20128.png"],
            redirect: AppMetadata.Redirect(native: "fearless://", universal: nil)
        )
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if DEBUG
        let protectedKeychain = false
        #else
        let protectedKeychain = true
        #endif
        let client = WalletConnectClient(
            configuration: .init(
                projectId: configured, metadata: metadata,
                bundleId: Bundle.main.bundleIdentifier,
                userAgent: "wc-2/fearless-wallet-macos-\(version)/macOS-\(os.majorVersion).\(os.minorVersion)"
            ),
            stateStore: UserDefaultsStateStore(defaults: .standard, key: UserDefaultsStateStore.defaultKey + suffix),
            secretStore: KeychainSecretStore(
                service: KeychainSecretStore.defaultService + ".mac" + suffix, accessGroup: nil,
                // Ad-hoc Debug builds use the macOS login keychain. The protected
                // keychain requires the team signature and entitlement in Release.
                usesDataProtectionKeychain: protectedKeychain
            )
        )
        self.init(client: client, hasProjectID: Self.isValidProjectID(configured))
    }

    init(client: WalletConnectClient, hasProjectID: Bool = true) {
        self.client = client
        self.hasProjectID = hasProjectID
        subscription = client.events.receive(on: DispatchQueue.main).sink { [weak self] event in
            self?.onEvent?(event)
        }
    }

    static func isValidProjectID(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    public func start() async throws {
        guard hasProjectID else { throw SolanaConnectConfigurationError() }
        if let startup {
            try await startup.value
            return
        }
        let task = Task { try await client.start() }
        startup = task
        do {
            try await task.value
        } catch {
            startup = nil
            throw error
        }
    }

    public func pair(_ uri: String) async throws {
        guard let normalized = try PairingInput.link(uri) else { return }
        let pairing = try WalletConnectURI(uriString: normalized)
        try await start()
        try await client.pair(uri: pairing)
    }

    public static func namespaces(for proposal: Session.Proposal, address: String) throws -> [String: SessionNamespace] {
        let chains = [mainnet, legacyMainnet].compactMap { Blockchain($0) }
        let accounts = chains.compactMap { Account(blockchain: $0, address: address) }
        guard accounts.count == chains.count else { throw AutoNamespacesError.requiredAccountsNotSatisfied }
        return try AutoNamespaces.build(
            sessionProposal: proposal, chains: chains, methods: ["solana_signTransaction", "solana_signAllTransactions", "solana_signAndSendTransaction", "solana_signMessage"],
            events: [], accounts: accounts
        )
    }

    public func approve(_ proposal: Session.Proposal, address: String) async throws {
        let namespaces = try Self.namespaces(for: proposal, address: address)
        try await client.approve(proposalId: proposal.id, namespaces: namespaces)
    }

    public func reject(_ proposal: Session.Proposal) async throws {
        try await reject(proposal, reason: .userRejected)
    }

    public func reject(_ proposal: Session.Proposal, reason: RejectionReason) async throws {
        try await client.reject(proposalId: proposal.id, reason: reason)
    }

    public func respond(_ request: Request, result: RPCResult) async throws {
        try await client.respond(topic: request.topic, requestId: request.id, response: result)
    }

    public func isPending(_ request: Request) async -> Bool {
        await client.isPending(topic: request.topic, requestId: request.id)
    }

    public func disconnect(_ topic: String) async throws {
        try await client.disconnect(topic: topic)
    }

    public func forgetAll() async {
        await client.disconnectAll()
    }
}

private struct SolanaConnectConfigurationError: LocalizedError {
    var errorDescription: String? { "This build is missing its WalletConnect relay project ID." }
}
