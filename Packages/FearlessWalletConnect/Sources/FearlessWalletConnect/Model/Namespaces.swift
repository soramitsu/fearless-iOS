import Foundation

/// Exact methods handled by the wallet. A request in one family cannot authorize another.
public enum WalletConnectSigningMethod: String, CaseIterable, Sendable {
    case polkadotSignTransaction = "polkadot_signTransaction"
    case polkadotSignMessage = "polkadot_signMessage"
    case ethereumSignTransaction = "eth_signTransaction"
    case ethereumSendTransaction = "eth_sendTransaction"
    case ethereumPersonalSign = "personal_sign"
    case ethereumSignTypeData = "eth_signTypedData"
    case ethereumSignTypeDataV4 = "eth_signTypedData_v4"

    public var namespace: String {
        switch self {
        case .polkadotSignTransaction, .polkadotSignMessage:
            return "polkadot"
        case .ethereumSignTransaction, .ethereumSendTransaction, .ethereumPersonalSign,
             .ethereumSignTypeData, .ethereumSignTypeDataV4:
            return "eip155"
        }
    }
}

/// The Solana methods, which only the Mac app offers. They are not in `WalletConnectSigningMethod`, because the iPhone app
/// offers every method of that list.
public enum WalletConnectSolanaMethod: String, CaseIterable, Sendable {
    case signTransaction = "solana_signTransaction"
    case signAllTransactions = "solana_signAllTransactions"
    case signAndSendTransaction = "solana_signAndSendTransaction"
    case signMessage = "solana_signMessage"
}

enum WalletConnectMethodFamily {
    /// The namespace whose accounts a method may use. Nil for a method that no wallet of this package handles.
    static func namespace(of method: String) -> String? {
        if let signing = WalletConnectSigningMethod(rawValue: method) { return signing.namespace }
        if WalletConnectSolanaMethod(rawValue: method) != nil { return "solana" }
        return ethereumQuestions.contains(method) ? "eip155" : nil
    }

    /// The Mac app answers these from the approved account. They sign nothing.
    private static let ethereumQuestions: Set<String> = ["eth_accounts", "eth_chainId"]
}

/// What a proposal asks for in one namespace, or in one chain when its key is a chain id (CAIP-25).
public struct ProposalNamespace: Hashable, Sendable, Codable {
    public let chains: [Blockchain]?
    public let methods: Set<String>
    public let events: Set<String>

    public init(chains: [Blockchain]? = nil, methods: Set<String>, events: Set<String>) {
        self.chains = chains
        self.methods = methods
        self.events = events
    }

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "methods": .array(methods.sorted().map(JSONValue.string)),
            "events": .array(events.sorted().map(JSONValue.string))
        ]
        if let chains {
            object["chains"] = .array(chains.map { .string($0.absoluteString) })
        }
        return .object(object)
    }

    /// The chains this entry covers: its list, or the chain its key names.
    public func coveredChains(key: String) -> [Blockchain] {
        if let chain = Blockchain(key) {
            guard chains == nil || chains == [chain] else { return [] }
            return [chain]
        }
        guard let chains, chains.allSatisfy({ $0.namespace == key }) else { return [] }
        return chains
    }

    // Preserve the existing warning-and-continue path for required EVM network commands.
    // Neither command can enter the signing path.
    public static let networkCommands: Set<String> = ["wallet_addEthereumChain", "wallet_switchEthereumChain"]

    /// An absent proposal record is not evidence of a signing permission.
    static func requestedMethods(
        on chain: Blockchain,
        required: [String: ProposalNamespace],
        optional: [String: ProposalNamespace]?
    ) -> Set<String> {
        var methods = Set<String>()
        for entries in [required, optional ?? [:]] {
            for key in [chain.namespace, chain.absoluteString] {
                guard let entry = entries[key], entry.coveredChains(key: key).contains(chain) else { continue }
                methods.formUnion(entry.methods.filter {
                    WalletConnectMethodFamily.namespace(of: $0) == chain.namespace
                })
            }
        }
        if chain.namespace == "eip155" {
            for key in [chain.namespace, chain.absoluteString] {
                guard let entry = required[key], entry.coveredChains(key: key).contains(chain) else { continue }
                methods.formUnion(entry.methods.intersection(networkCommands))
            }
        }
        return methods
    }
}

/// What a session grants in one namespace: CAIP-10 accounts and the methods and events the dApp may use.
public struct SessionNamespace: Hashable, Sendable, Codable {
    public var chains: [Blockchain]?
    public var accounts: [Account]
    public var methods: Set<String>
    public var events: Set<String>

    public init(chains: [Blockchain]? = nil, accounts: [Account], methods: Set<String>, events: Set<String>) {
        self.chains = chains
        self.accounts = accounts
        self.methods = methods
        self.events = events
    }

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "accounts": .array(accounts.map { .string($0.absoluteString) }),
            "methods": .array(methods.sorted().map(JSONValue.string)),
            "events": .array(events.sorted().map(JSONValue.string))
        ]
        if let chains {
            object["chains"] = .array(chains.map { .string($0.absoluteString) })
        }
        return .object(object)
    }
}

public enum AutoNamespacesError: Error, Equatable, LocalizedError {
    case requiredChainsNotSatisfied
    case requiredAccountsNotSatisfied
    case requiredMethodsNotSatisfied
    case requiredEventsNotSatisfied
    case emptySessionNamespacesForbidden

    public var errorDescription: String? {
        switch self {
        case .requiredChainsNotSatisfied:
            return "The wallet does not support every chain the app requires."
        case .requiredAccountsNotSatisfied:
            return "The wallet has no account on a chain the app requires."
        case .requiredMethodsNotSatisfied:
            return "The wallet does not support every method the app requires."
        case .requiredEventsNotSatisfied:
            return "The wallet does not support every event the app requires."
        case .emptySessionNamespacesForbidden:
            return "Nothing the app asked for can be granted."
        }
    }
}

/// Build permissions separately on each approved chain. A family-wide key is safe only when
/// each included chain grants the same methods and events.
public enum AutoNamespaces {
    public static func build(
        sessionProposal: Session.Proposal,
        chains: [Blockchain],
        methods: [String],
        events: [String],
        accounts: [Account],
        selectedOptionalChains: Set<Blockchain>? = nil
    ) throws -> [String: SessionNamespace] {
        let supportedChains = Set(chains)
        let optionalChains = selectedOptionalChains ?? supportedChains
        let supportedMethods = Set(methods)
        let supportedEvents = Set(events)
        let accountsByChain = Dictionary(grouping: accounts.orderedUnique(), by: \.blockchain)
        var byChain: [Blockchain: SessionNamespace] = [:]
        var order = [Blockchain]()

        for required in [true, false] {
            let entries = required ? sessionProposal.requiredNamespaces : sessionProposal.optionalNamespaces ?? [:]
            for key in entries.keys.sorted() {
                guard let entry = entries[key] else { continue }
                let requested = entry.coveredChains(key: key)
                guard let family = requested.first?.namespace else {
                    if required { throw AutoNamespacesError.requiredChainsNotSatisfied }
                    continue
                }
                let eligible = requested.filter { supportedChains.contains($0) && (required || optionalChains.contains($0)) }
                if required && eligible.count != requested.count {
                    throw AutoNamespacesError.requiredChainsNotSatisfied
                }
                let granted = entry.methods.intersection(supportedMethods).filter {
                    WalletConnectMethodFamily.namespace(of: $0) == family
                        || (required && family == "eip155" && ProposalNamespace.networkCommands.contains($0))
                }
                if required && granted != entry.methods {
                    throw AutoNamespacesError.requiredMethodsNotSatisfied
                }
                if required && !entry.events.isSubset(of: supportedEvents) {
                    throw AutoNamespacesError.requiredEventsNotSatisfied
                }
                // Keep address-only requests empty. Do not add an account for unsupported optional methods.
                if !entry.methods.isEmpty && granted.isEmpty { continue }
                for chain in eligible {
                    guard let chainAccounts = accountsByChain[chain] else {
                        if required { throw AutoNamespacesError.requiredAccountsNotSatisfied }
                        continue
                    }
                    if byChain[chain] == nil {
                        order.append(chain)
                        byChain[chain] = SessionNamespace(chains: [chain], accounts: chainAccounts, methods: [], events: [])
                    }
                    byChain[chain]?.methods.formUnion(granted)
                    byChain[chain]?.events.formUnion(entry.events.intersection(supportedEvents))
                }
            }
        }

        guard !order.isEmpty else { throw AutoNamespacesError.emptySessionNamespacesForbidden }
        var result: [String: SessionNamespace] = [:]
        for (family, chains) in Dictionary(grouping: order, by: \.namespace) {
            let grants = chains.compactMap { byChain[$0] }
            guard let first = grants.first else { continue }
            if grants.allSatisfy({ $0.methods == first.methods && $0.events == first.events }) {
                // Some providers choose the initial network from the first account.
                result[family] = SessionNamespace(
                    chains: chains, accounts: grants.flatMap(\.accounts), methods: first.methods, events: first.events
                )
            } else {
                for chain in chains { result[chain.absoluteString] = byChain[chain] }
            }
        }
        return result
    }
}

extension Array where Element: Hashable {
    func orderedUnique() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
