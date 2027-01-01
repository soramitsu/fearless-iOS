import FearlessWalletConnect
import WalletCore

/// WalletConnect uses two mainnet identifiers for the same Solana account.
struct WebsiteNetworks {
    static let solanaMainnet = "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp"
    static let legacySolanaMainnet = "solana:4sGjMW1sUnHzSxGspuhpqLDx6wiyjNtZ"

    let evmChains: [Chain]

    init(catalog: [Chain] = []) {
        evmChains = catalog.filter { $0.ecosystem == .evm && $0.evmChainID != nil }
    }

    func name(for chain: Blockchain) -> String {
        if chain.namespace == "solana" { return "Solana Mainnet" }
        return evmChains.first { $0.id.rawValue == chain.absoluteString }?.name ?? chain.absoluteString
    }

    /// A grant's key names a family ("eip155") or one network ("eip155:1").
    private static func family(of key: String) -> String { Blockchain(key)?.namespace ?? key }

    /// The Ethereum networks a connection can be limited to. Empty when the website asks for at most one.
    func selectableEVM(for proposal: Session.Proposal, addresses: [Ecosystem: String],
                       transactions: Bool = true, permits: Bool = true) -> [Chain] {
        func grants(_ network: ChainID?) -> [String: SessionNamespace]? {
            try? namespaces(for: proposal, addresses: addresses, evmNetwork: network, transactions: transactions, permits: permits)
        }
        let accounts = grants(nil)?.filter { Self.family(of: $0.key) == "eip155" }.values.flatMap(\.accounts) ?? []
        guard accounts.count > 1 else { return [] }
        return evmChains.filter { grants($0.id) != nil }
    }

    /// Networks of one family share a grant only when the website asked the same of each. Otherwise each has its own.
    func namespaces(for proposal: Session.Proposal, addresses: [Ecosystem: String], evmNetwork: ChainID? = nil,
                    transactions: Bool = true, permits: Bool = true) throws -> [String: SessionNamespace] {
        let supported = ["eip155", "solana"]
        guard proposal.requiredNamespaces.keys.allSatisfy({ supported.contains(Self.family(of: $0)) }) else {
            throw AutoNamespacesError.requiredChainsNotSatisfied
        }
        var grants: [String: SessionNamespace] = [:]
        for family in supported {
            let required = proposal.requiredNamespaces.filter { Self.family(of: $0.key) == family }
            let optional = proposal.optionalNamespaces?.filter { Self.family(of: $0.key) == family } ?? [:]
            guard !required.isEmpty || !optional.isEmpty else { continue }
            let solana = family == "solana"
            guard let address = addresses[solana ? .solana : .evm] else {
                if required.isEmpty { continue }
                throw AutoNamespacesError.requiredAccountsNotSatisfied
            }
            let identifiers = solana ? [Self.solanaMainnet, Self.legacySolanaMainnet] :
                evmChains.filter { evmNetwork == nil || $0.id == evmNetwork }.map(\.id.rawValue)
            let chains = identifiers.compactMap(Blockchain.init(_:))
            let accounts = chains.compactMap { Account(blockchain: $0, address: address) }
            guard accounts.count == chains.count else { throw AutoNamespacesError.requiredAccountsNotSatisfied }
            // Each family can grant only its own methods, even in mixed proposals.
            let subset = Session.Proposal(id: proposal.id, pairingTopic: proposal.pairingTopic, proposer: proposal.proposer,
                                          requiredNamespaces: required, optionalNamespaces: optional,
                                          sessionProperties: proposal.sessionProperties, expiryDate: proposal.expiryDate)
            var methods = solana ? ["solana_signTransaction", "solana_signAllTransactions", "solana_signAndSendTransaction", "solana_signMessage"] : ["personal_sign", "eth_accounts", "eth_chainId"]
            if !solana, transactions { methods += ["eth_sendTransaction", "eth_signTransaction"] }
            if !solana, permits { methods.append("eth_signTypedData_v4") }
            do {
                let granted = try AutoNamespaces.build(
                    sessionProposal: subset, chains: chains,
                    methods: methods,
                    events: solana ? [] : ["accountsChanged", "chainChanged"], accounts: accounts
                )
                grants.merge(granted) { _, new in new }
            } catch AutoNamespacesError.emptySessionNamespacesForbidden where required.isEmpty { continue }
        }
        if let evmNetwork {
            // An optional, unsupported EVM entry may have been omitted while Solana succeeded.
            guard grants["eip155"]?.accounts.map(\.blockchain.absoluteString) == [evmNetwork.rawValue] else {
                throw AutoNamespacesError.requiredChainsNotSatisfied
            }
        }
        guard !grants.isEmpty else { throw AutoNamespacesError.emptySessionNamespacesForbidden }
        return grants
    }
}
