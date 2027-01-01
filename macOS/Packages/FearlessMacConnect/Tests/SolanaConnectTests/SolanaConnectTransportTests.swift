import FearlessWalletConnect
import WalletCore
import XCTest
@testable import SolanaConnect

@MainActor
final class SolanaConnectTransportTests: XCTestCase {
    private let address = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"

    private func proposal(required: [String: ProposalNamespace] = [:],
                          optional: [String: ProposalNamespace] = [:]) -> Session.Proposal {
        .init(id: 12, pairingTopic: "pair",
              proposer: .init(name: "Test", description: "", url: "https://example.com", icons: []),
              requiredNamespaces: required, optionalNamespaces: optional,
              sessionProperties: nil, expiryDate: .distantFuture)
    }

    func testWalletConnectSolanaAdapterNegotiatesBothMainnetIDsAndOnlySupportedMethods() throws {
        let chains = [WebsiteNetworks.solanaMainnet, WebsiteNetworks.legacySolanaMainnet].compactMap(Blockchain.init(_:))
        let entry = ProposalNamespace(chains: chains,
                                      methods: ["solana_signMessage", "solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions", "unknown"],
                                      events: [])
        let namespaces = try WebsiteNetworks().namespaces(for: proposal(optional: ["solana": entry]), addresses: [.solana: address])
        let granted = try XCTUnwrap(namespaces["solana"])
        XCTAssertEqual(granted.accounts.map(\.absoluteString), chains.map { "\($0.absoluteString):\(address)" })
        XCTAssertEqual(Set(granted.methods), ["solana_signMessage", "solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions"])
        XCTAssertTrue(granted.events.isEmpty)
    }

    func testUnsupportedRequiredChainsMethodsAndMissingAccountCannotSettle() throws {
        let chain = try XCTUnwrap(Blockchain(WebsiteNetworks.solanaMainnet))
        let devnet = try XCTUnwrap(Blockchain("solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1"))
        let entries = [
            ProposalNamespace(chains: [devnet], methods: ["solana_signMessage"], events: []),
            ProposalNamespace(chains: [chain], methods: ["solana_signTypedData"], events: [])
        ]
        for entry in entries {
            XCTAssertThrowsError(try WebsiteNetworks().namespaces(for: proposal(required: ["solana": entry]), addresses: [.solana: address]))
        }
        let valid = ProposalNamespace(chains: [chain], methods: ["solana_signMessage"], events: [])
        XCTAssertThrowsError(try WebsiteNetworks().namespaces(for: proposal(required: ["solana": valid]), addresses: [.solana: ""]))
    }

    func testMixedProposalsBindEachMethodToItsOwnNetworkAndAccount() throws {
        let evm = try XCTUnwrap(Blockchain("eip155:1"))
        let eth = Chain(id: "eip155:1", name: "Ethereum", ecosystem: .evm, isTestnet: false, evmChainID: 1,
                        nativeAssetID: .native("eip155:1"), explorer: nil, sortOrder: 0)
        let networks = WebsiteNetworks(catalog: [eth])
        let sol = try XCTUnwrap(Blockchain(WebsiteNetworks.solanaMainnet))
        let ethAddress = "0x" + String(repeating: "cd", count: 20)
        let ethEntry = ProposalNamespace(chains: [evm], methods: ["personal_sign", "eth_accounts", "eth_chainId"], events: ["chainChanged", "accountsChanged"])
        let solEntry = ProposalNamespace(chains: [sol], methods: ["solana_signMessage", "personal_sign"], events: [])
        let both = proposal(required: ["eip155:1": ethEntry], optional: ["solana": solEntry])
        let result = try networks.namespaces(for: both, addresses: [.evm: ethAddress, .solana: address])
        XCTAssertEqual(result["eip155"]?.accounts.map(\.absoluteString), ["eip155:1:" + ethAddress])
        XCTAssertEqual(result["eip155"]?.methods, ethEntry.methods)
        XCTAssertEqual(result["solana"]?.methods, ["solana_signMessage"])
        XCTAssertEqual(result["solana"]?.accounts.map(\.address), [address])
        XCTAssertEqual(try networks.namespaces(for: both, addresses: [.evm: ethAddress]).keys.sorted(), ["eip155"])
        XCTAssertThrowsError(try networks.namespaces(for: both, addresses: [.solana: address]))
        let invalid = ProposalNamespace(chains: [evm], methods: ["solana_signMessage"], events: [])
        XCTAssertThrowsError(try networks.namespaces(for: proposal(required: ["eip155": invalid]), addresses: [.evm: ethAddress]))
        XCTAssertEqual(networks.name(for: evm), "Ethereum")
    }

    func testSingleEVMNetworkRestrictsOptionalGrantsAndPreservesRequiredGrants() throws {
        let ethereum = try XCTUnwrap(Blockchain("eip155:1"))
        let sepolia = try XCTUnwrap(Blockchain("eip155:11155111"))
        let polygon = try XCTUnwrap(Blockchain("eip155:137"))
        let solana = try XCTUnwrap(Blockchain(WebsiteNetworks.solanaMainnet))
        let networks = WebsiteNetworks(catalog: [ethereum, sepolia, polygon].map {
            let id = ChainID(rawValue: $0.absoluteString)
            return Chain(id: id, name: $0.reference, ecosystem: .evm, isTestnet: $0 == sepolia, evmChainID: UInt64($0.reference),
                         nativeAssetID: .native(id), explorer: nil, sortOrder: 0)
        })
        let addresses: [Ecosystem: String] = [.evm: "0x" + String(repeating: "ab", count: 20), .solana: address]
        let eth = ProposalNamespace(chains: [ethereum], methods: ["personal_sign"], events: [])
        let test = ProposalNamespace(chains: [sepolia], methods: ["eth_sendTransaction"], events: ["chainChanged"])
        let sol = ProposalNamespace(chains: [solana], methods: ["solana_signMessage"], events: [])
        let mixed = proposal(required: ["solana": sol], optional: ["eip155:1": eth, "eip155:11155111": test])
        let all = try networks.namespaces(for: mixed, addresses: addresses)
        // The website asked something else of each network, so neither gets what was asked of the other.
        XCTAssertEqual(all.keys.sorted(), ["eip155:1", "eip155:11155111", "solana"])
        XCTAssertEqual(all["eip155:1"]?.accounts.map(\.blockchain), [ethereum])
        XCTAssertEqual(all["eip155:1"]?.methods, eth.methods)
        XCTAssertEqual(all["eip155:1"]?.events, [])
        XCTAssertEqual(all["eip155:11155111"]?.accounts.map(\.blockchain), [sepolia])
        XCTAssertEqual(all["eip155:11155111"]?.methods, test.methods)
        XCTAssertEqual(all["eip155:11155111"]?.events, test.events)
        XCTAssertEqual(networks.selectableEVM(for: mixed, addresses: addresses).map(\.id), ["eip155:1", "eip155:11155111"])
        let scoped = try networks.namespaces(for: mixed, addresses: addresses, evmNetwork: "eip155:11155111")
        XCTAssertEqual(scoped["solana"], all["solana"])
        XCTAssertEqual(scoped["eip155"]?.accounts.map(\.absoluteString), [sepolia.absoluteString + ":" + (try XCTUnwrap(addresses[.evm]))])
        XCTAssertEqual(scoped["eip155"]?.chains, [sepolia])
        XCTAssertEqual(scoped["eip155"]?.methods, test.methods)
        XCTAssertEqual(scoped["eip155"]?.events, test.events)
        for invalid: ChainID in ["eip155:137", "eip155:42431", "solana:invalid"] {
            XCTAssertThrowsError(try networks.namespaces(for: mixed, addresses: addresses, evmNetwork: invalid))
        }
        XCTAssertThrowsError(try networks.namespaces(for: mixed, addresses: [.solana: address], evmNetwork: "eip155:11155111"))
        let requiresEthereum = proposal(required: ["eip155:1": eth], optional: ["eip155:11155111": test])
        XCTAssertThrowsError(try networks.namespaces(for: requiresEthereum, addresses: addresses, evmNetwork: "eip155:11155111"))
        XCTAssertEqual(try networks.namespaces(for: requiresEthereum, addresses: addresses, evmNetwork: "eip155:1")["eip155"]?.methods, eth.methods)
        XCTAssertEqual(try networks.namespaces(for: requiresEthereum, addresses: addresses).keys.sorted(), ["eip155:1", "eip155:11155111"])
        XCTAssertEqual(networks.selectableEVM(for: requiresEthereum, addresses: addresses).map(\.id), ["eip155:1"])
        let same = proposal(optional: ["eip155": ProposalNamespace(chains: [ethereum, sepolia], methods: ["personal_sign"], events: [])])
        XCTAssertEqual(try networks.namespaces(for: same, addresses: addresses)["eip155"]?.accounts.map(\.blockchain), [ethereum, sepolia])
        XCTAssertEqual(networks.selectableEVM(for: same, addresses: addresses).map(\.id), ["eip155:1", "eip155:11155111"])
        XCTAssertTrue(networks.selectableEVM(for: proposal(optional: ["eip155:1": eth]), addresses: addresses).isEmpty)
        let bothRequired = proposal(required: ["eip155": ProposalNamespace(chains: [ethereum, sepolia], methods: ["personal_sign"], events: [])])
        XCTAssertThrowsError(try networks.namespaces(for: bothRequired, addresses: addresses, evmNetwork: "eip155:1"))
    }

    func testMissingProjectIDIsReportedBeforePairing() async {
        let store = InMemoryWalletConnectStore()
        let sdk = WalletConnectClient(configuration: .init(projectId: "", metadata: proposal().proposer,
                                                            bundleId: nil, userAgent: "test"),
                                      stateStore: store, secretStore: store)
        let transport = SolanaConnectTransport(client: sdk, hasProjectID: false)
        do {
            try await transport.start()
            XCTFail("A wallet without a relay project ID cannot connect")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("project ID"))
        }
        XCTAssertTrue(transport.sessions.isEmpty)
        await transport.forgetAll()
        XCTAssertFalse(SolanaConnectTransport.isValidProjectID(String(repeating: "z", count: 32)))
        XCTAssertTrue(SolanaConnectTransport.isValidProjectID(String(repeating: "a1", count: 16)))
    }

    func testAdHocMacPersistsTopicSecretsInTheSelectedProfileKeychain() throws {
        let service = "jp.co.soramitsu.fearlesswallet.test." + UUID().uuidString
        let profile = KeychainSecretStore(service: service, accessGroup: nil, usesDataProtectionKeychain: false)
        XCTAssertNil(try profile.loadSecrets())
        defer {
            profile.deleteSecrets()
            XCTAssertNil(try profile.loadSecrets(), "The temporary WalletConnect profile must be removed")
        }
        let data = Data("test relay state".utf8)
        try profile.saveSecrets(data)
        let reopened = KeychainSecretStore(service: service, accessGroup: nil, usesDataProtectionKeychain: false)
        XCTAssertEqual(try reopened.loadSecrets(), data)
        try reopened.saveSecrets(Data([42]))
        XCTAssertEqual(try profile.loadSecrets(), Data([42]))
        let other = KeychainSecretStore(service: service + ".other", accessGroup: nil, usesDataProtectionKeychain: false)
        XCTAssertNil(try other.loadSecrets())
    }
}
