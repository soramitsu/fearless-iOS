import FearlessWalletConnect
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
        let chains = [SolanaConnectTransport.mainnet, SolanaConnectTransport.legacyMainnet].compactMap(Blockchain.init(_:))
        let entry = ProposalNamespace(chains: chains,
                                      methods: ["solana_signMessage", "solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions", "unknown"],
                                      events: [])
        let namespaces = try SolanaConnectTransport.namespaces(for: proposal(optional: ["solana": entry]), address: address)
        let granted = try XCTUnwrap(namespaces["solana"])
        XCTAssertEqual(granted.accounts.map(\.absoluteString), chains.map { "\($0.absoluteString):\(address)" })
        XCTAssertEqual(Set(granted.methods), ["solana_signMessage", "solana_signTransaction", "solana_signAndSendTransaction", "solana_signAllTransactions"])
        XCTAssertTrue(granted.events.isEmpty)
    }

    func testUnsupportedRequiredChainsMethodsAndMissingAccountCannotSettle() throws {
        let chain = try XCTUnwrap(Blockchain(SolanaConnectTransport.mainnet))
        let devnet = try XCTUnwrap(Blockchain("solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1"))
        let entries = [
            ProposalNamespace(chains: [devnet], methods: ["solana_signMessage"], events: []),
            ProposalNamespace(chains: [chain], methods: ["solana_signTypedData"], events: [])
        ]
        for entry in entries {
            XCTAssertThrowsError(try SolanaConnectTransport.namespaces(for: proposal(required: ["solana": entry]), address: address))
        }
        let valid = ProposalNamespace(chains: [chain], methods: ["solana_signMessage"], events: [])
        XCTAssertThrowsError(try SolanaConnectTransport.namespaces(for: proposal(required: ["solana": valid]), address: ""))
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
        defer { profile.deleteSecrets() }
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
