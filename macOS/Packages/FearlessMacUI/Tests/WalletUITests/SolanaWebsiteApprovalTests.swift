import FearlessWalletConnect
import WalletCore
import WalletPreviewSupport
import XCTest
@testable import SolanaConnect

@MainActor
final class SolanaWebsiteApprovalTests: XCTestCase {
    private let uri = "wc:" + String(repeating: "0", count: 64) + "@2?relay-protocol=irn&symKey=" + String(repeating: "1", count: 64)
    private let peer = AppMetadata(name: "Test site", description: "", url: "https://example.org", icons: [])
    private let verification = VerifyContext(origin: "https://example.org", validation: .valid, verifyUrl: "")

    func testHandoffWhileLockedApprovesOneAccountAndSignsOnlyAfterConsent() async throws {
        let base = PreviewWalletServices.make(scenario: .standard.instant())
        let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                      balances: base.balances, prices: base.prices, transfers: base.transfers,
                                      activity: base.activity, solanaDApps: ExampleWebsiteSigner())
        let wallet = try await services.wallets.addWallet(name: "Solana", source: .seed(hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard))
        let address = try await services.wallets.address(of: wallet.id, on: .solanaMainnet)
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: services, transport: relay)
        await model.vaultChanged(.locked)
        await model.open(uri)
        XCTAssertTrue(relay.pairings.isEmpty)
        await model.vaultChanged(.unlocked)
        XCTAssertEqual(relay.pairings, [uri])
        let chain = try XCTUnwrap(Blockchain("solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp"))
        let proposal = Session.Proposal(id: 1, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["solana": .init(chains: [chain], methods: ["solana_signMessage"], events: [])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
        relay.onEvent?(.sessionProposal(proposal, verification))
        let prompt = try XCTUnwrap(model.prompts.first)
        XCTAssertEqual(prompt.site, "example.org")
        XCTAssertTrue(prompt.verified)
        XCTAssertTrue(relay.sessions.isEmpty)
        await model.approve(prompt, walletID: wallet.id, addresses: [.solana: address])
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(model.sessions.first?.accounts.first?.address, address)

        let request = Request(id: 123, topic: "session", method: "solana_signMessage",
                              params: AnyCodable(["message": "text", "pubkey": address]), chainId: chain)
        relay.onEvent?(.sessionRequest(request, verification))
        let signature = try XCTUnwrap(model.prompts.first)
        await model.approve(signature, walletID: wallet.id, addresses: [.solana: address])
        XCTAssertTrue(relay.answers.isEmpty)
        await model.approve(signature, walletID: wallet.id, addresses: [.solana: address], approval: .password("fixture"))
        XCTAssertEqual(relay.answers, [.response(AnyCodable(["signature": "approved"]))])

        relay.onEvent?(.sessionRequest(request, verification))
        await model.decline(try XCTUnwrap(model.prompts.first))
        XCTAssertEqual(relay.answers.last, .error(.init(code: 4001, message: "User rejected the request.")))
        relay.onEvent?(.sessionRequest(request, verification))
        relay.onEvent?(.requestExpired(id: request.id, topic: request.topic))
        XCTAssertTrue(model.prompts.isEmpty)
        await model.disconnect("session")
        XCTAssertTrue(model.sessions.isEmpty)
    }

    func testColdHandoffSurvivesInitialVaultState() async {
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: PreviewWalletServices.make(), transport: relay)
        await model.open(uri)
        let pending = model.notice
        XCTAssertNotNil(pending)
        await model.vaultChanged(.uninitialized)
        XCTAssertEqual(model.notice, pending)
        await model.vaultChanged(.unlocked)
        XCTAssertEqual(relay.pairings, [uri])

        let locked = SolanaConnectModel(services: PreviewWalletServices.make(), transport: WebsiteTestTransport())
        await locked.open(uri + "&expiryTimestamp=1")
        await locked.vaultChanged(.locked)
        XCTAssertEqual(locked.failure, PairingInputError.expired.localizedDescription)
    }

    func testEthereumWebsiteOnlyReceivesApprovedAccountAndReviewedSignature() async throws {
        let base = PreviewWalletServices.make(scenario: .standard.instant())
        let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                      balances: base.balances, prices: base.prices, transfers: base.transfers,
                                      activity: base.activity, evmDApps: ExampleEVMSigner())
        let wallet = try await services.wallets.addWallet(name: "EVM", source: .seed(hex: String(repeating: "02", count: 32), ecosystem: .evm, options: .standard))
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: services, transport: relay)
        await model.vaultChanged(.unlocked)
        let addresses = try await model.addresses(for: wallet)
        let address = try XCTUnwrap(addresses[.evm])
        let chain = try XCTUnwrap(Blockchain("eip155:1"))
        let proposal = Session.Proposal(id: 17, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["eip155": .init(chains: [chain], methods: ["personal_sign", "eth_accounts", "eth_chainId"], events: ["accountsChanged", "chainChanged"])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: .distantFuture)
        relay.onEvent?(.sessionProposal(proposal, verification))
        let connect = try XCTUnwrap(model.prompts.first)
        XCTAssertTrue(relay.sessions.isEmpty)
        await model.approve(connect, walletID: wallet.id, addresses: [.evm: "wrong wallet"])
        XCTAssertTrue(relay.sessions.isEmpty)
        await model.approve(connect, walletID: wallet.id, addresses: addresses)
        await model.reconcileAccounts()
        XCTAssertEqual(model.sessions.first?.accounts.first?.address, address)
        let request = Request(id: 9, topic: "session", method: "personal_sign", params: AnyCodable(["0x4869", address.lowercased()]), chainId: chain)
        relay.onEvent?(.sessionRequest(request, verification))
        let prompt = try XCTUnwrap(model.prompts.first)
        guard case let .sign(_, _, _, approved, .personalMessage(hex, text)) = prompt else { return XCTFail("Expected message review") }
        XCTAssertEqual(text, "Hi")
        XCTAssertEqual(hex, "0x4869")
        XCTAssertEqual(approved, address)
        await model.approve(prompt, walletID: wallet.id, addresses: addresses)
        XCTAssertTrue(relay.answers.isEmpty)
        await model.approve(prompt, walletID: wallet.id, addresses: addresses, approval: .password("fixture"))
        XCTAssertEqual(relay.answers.last, .response(AnyCodable("0xsigned")))
        for (method, expected) in [("eth_accounts", AnyCodable([address])), ("eth_chainId", AnyCodable("0x1"))] {
            let query = Request(topic: "session", method: method, params: AnyCodable([String]()), chainId: chain)
            relay.onEvent?(.sessionRequest(query, verification))
            await Task.yield()
            XCTAssertEqual(relay.answers.last, .response(expected))
        }
        let other = Request(topic: "session", method: "personal_sign", params: AnyCodable(["0x4869", "0x99"]), chainId: chain)
        relay.onEvent?(.sessionRequest(other, verification))
        await Task.yield()
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(relay.answers.last, .error(.invalidParams))
        try await services.wallets.deleteWallet(wallet.id)
        await model.reconcileAccounts()
        XCTAssertTrue(model.sessions.isEmpty)
    }

    func testDeclinesMismatchedOriginsAndUnsupportedNamespacesAndClearsExpiredProposals() async throws {
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: PreviewWalletServices.make(), transport: relay)
        let chain = try XCTUnwrap(Blockchain("solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp"))
        func proposal(_ method: String) -> Session.Proposal {
            .init(id: 7, pairingTopic: "pair", proposer: peer, requiredNamespaces: ["solana": .init(chains: [chain], methods: [method], events: [])],
                  optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
        }
        relay.onEvent?(.sessionProposal(proposal("eth_sign"), verification))
        XCTAssertTrue(model.prompts.isEmpty)
        relay.onEvent?(.sessionProposal(proposal("solana_signMessage"), .init(origin: "https://another.example", validation: .invalid, verifyUrl: "")))
        XCTAssertTrue(model.prompts.isEmpty)
        relay.onEvent?(.sessionProposal(proposal("solana_signMessage"), verification))
        XCTAssertEqual(model.prompts.count, 1)
        relay.onEvent?(.proposalExpired(id: 7))
        XCTAssertTrue(model.prompts.isEmpty)
        await Task.yield()
        XCTAssertEqual(Set(relay.refusals.map(\.code)), [5000, 5101])
        await model.vaultChanged(.uninitialized)
        XCTAssertTrue(relay.forgot)
    }
}

private struct ExampleEVMSigner: EVMDAppSigning {
    func review(message: String) throws -> String {
        guard message == "0x4869" else { throw WalletError.transferRejected("Unexpected message") }
        return "Hi"
    }
    func sign(message: String, address: String, walletID: WalletID, approval: UserApproval) async throws -> String {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        return "0xsigned"
    }
}

private struct ExampleWebsiteSigner: SolanaDAppSigning {
    func review(_ payload: SolanaDAppPayload, address: String) throws -> SolanaDAppReview { .message("Test message") }
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        return .init(signature: "approved")
    }
}

@MainActor
private final class WebsiteTestTransport: ConnectionTransport {
    var onEvent: ((WalletConnectClient.Event) -> Void)?
    var sessions: [Session] = []
    var pairings: [String] = []
    var answers: [RPCResult] = []
    var refusals: [RejectionReason] = []
    var forgot = false
    func start() async throws {}
    func pair(_ uri: String) async throws { pairings.append(uri) }
    func approve(_ proposal: Session.Proposal, namespaces: [String: SessionNamespace]) async throws {
        sessions = [Session(topic: "session", pairingTopic: proposal.pairingTopic, peer: proposal.proposer,
                            requiredNamespaces: proposal.requiredNamespaces, optionalNamespaces: nil,
                            namespaces: namespaces, sessionProperties: nil,
                            expiryDate: Date().addingTimeInterval(300))]
        onEvent?(.sessionsChanged(sessions))
    }
    func reject(_ proposal: Session.Proposal) async throws { refusals.append(.userRejected) }
    func reject(_ proposal: Session.Proposal, reason: RejectionReason) async throws { refusals.append(reason) }
    func respond(_ request: Request, result: RPCResult) async throws { answers.append(result) }
    func isPending(_ request: Request) async -> Bool { true }
    func disconnect(_ topic: String) async throws { sessions.removeAll { $0.topic == topic }; onEvent?(.sessionDeleted(topic: topic)) }
    func forgetAll() async { forgot = true }
}
