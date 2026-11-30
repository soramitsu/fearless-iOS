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
        let chain = try XCTUnwrap(Blockchain(SolanaConnectTransport.mainnet))
        let proposal = Session.Proposal(id: 1, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["solana": .init(chains: [chain], methods: ["solana_signMessage"], events: [])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
        relay.onEvent?(.sessionProposal(proposal, verification))
        let prompt = try XCTUnwrap(model.prompts.first)
        XCTAssertEqual(prompt.site, "example.org")
        XCTAssertTrue(prompt.verified)
        XCTAssertTrue(relay.sessions.isEmpty)
        await model.approve(prompt, walletID: wallet.id, address: address)
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(model.sessions.first?.accounts.first?.address, address)

        let request = Request(id: 123, topic: "session", method: "solana_signMessage",
                              params: AnyCodable(["message": "text", "pubkey": address]), chainId: chain)
        relay.onEvent?(.sessionRequest(request, verification))
        let signature = try XCTUnwrap(model.prompts.first)
        await model.approve(signature, walletID: wallet.id, address: address)
        XCTAssertTrue(relay.answers.isEmpty)
        await model.approve(signature, walletID: wallet.id, address: address, approval: .password("fixture"))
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

    func testBatchReviewAndSignAndSendUseDifferentWalletConnectResponses() async throws {
        let base = PreviewWalletServices.make(scenario: .standard.instant())
        let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                      balances: base.balances, prices: base.prices, transfers: base.transfers,
                                      activity: base.activity, solanaDApps: ExampleWebsiteSigner())
        let wallet = try await services.wallets.addWallet(name: "DEX", source: .seed(hex: String(repeating: "03", count: 32), ecosystem: .solana, options: .standard))
        let address = try await services.wallets.address(of: wallet.id, on: .solanaMainnet)
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: services, transport: relay)
        await model.vaultChanged(.unlocked)
        let chain = try XCTUnwrap(Blockchain(SolanaConnectTransport.mainnet))
        let methods = ["solana_signTransaction", "solana_signAllTransactions", "solana_signAndSendTransaction"]
        let proposal = Session.Proposal(id: 1, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["solana": .init(chains: [chain], methods: Set(methods), events: [])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
        try await relay.approve(proposal, address: address)

        func request(_ method: String, _ params: AnyCodable) {
            relay.onEvent?(.sessionRequest(Request(topic: "session", method: method, params: params, chainId: chain), verification))
        }
        func waitFor(_ condition: () -> Bool) async throws {
            let deadline = Date.now.addingTimeInterval(3)
            while !condition(), Date.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            XCTAssertTrue(condition())
        }
        request(methods[1], AnyCodable(["transactions": ["one", "two"]]))
        try await waitFor { !model.prompts.isEmpty }
        let batch = try XCTUnwrap(model.prompts.first)
        guard case let .sign(_, _, _, _, operations) = batch else { return XCTFail("Expected batch") }
        XCTAssertEqual(operations.map(\.review), [.message("one"), .message("two")])
        XCTAssertTrue(relay.answers.isEmpty)
        await model.approve(batch, walletID: wallet.id, address: address, approval: .password("fixture"))
        XCTAssertEqual(relay.answers, [.response(AnyCodable(["transactions": ["signed-one", "signed-two"]]))])

        request(methods[1], AnyCodable(["transactions": ["one", "unreviewable"]]))
        try await waitFor { relay.answers.count == 2 }
        XCTAssertTrue(model.prompts.isEmpty)
        guard case .error = relay.answers.last else { return XCTFail("Expected rejection of entire batch") }

        request(methods[2], AnyCodable(["transaction": "one"]))
        try await waitFor { !model.prompts.isEmpty }
        let send = try XCTUnwrap(model.prompts.first)
        await model.approve(send, walletID: wallet.id, address: address, approval: .password("wrong"))
        XCTAssertEqual(relay.answers.count, 2)
        await model.approve(send, walletID: wallet.id, address: address, approval: .password("fixture"))
        XCTAssertEqual(relay.answers.last, .response(AnyCodable(["signature": "network-txid"])))
        XCTAssertTrue(model.prompts.isEmpty)

        request(methods[0], AnyCodable(["transaction": "late"]))
        await model.disconnect("session")
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertTrue(model.prompts.isEmpty)
    }

    func testDeclinesMismatchedOriginsAndUnsupportedNamespacesAndClearsExpiredProposals() async throws {
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: PreviewWalletServices.make(), transport: relay)
        let chain = try XCTUnwrap(Blockchain(SolanaConnectTransport.mainnet))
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

private struct ExampleWebsiteSigner: SolanaDAppSigning {
    func review(_ payload: SolanaDAppPayload, address: String) throws -> SolanaDAppReview {
        if case let .transaction(wire) = payload {
            guard wire != "unreviewable" else { throw WalletError.unsupportedChain }
            return .message(wire)
        }
        return .message("Test message")
    }
    func broadcast(_ signed: SolanaDAppSignature) async throws -> String { "network-txid" }
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        if case let .transaction(wire) = payload { return .init(signature: "approved", transaction: "signed-" + wire) }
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
    func approve(_ proposal: Session.Proposal, address: String) async throws {
        sessions = [Session(topic: "session", pairingTopic: proposal.pairingTopic, peer: proposal.proposer,
                            requiredNamespaces: proposal.requiredNamespaces, optionalNamespaces: nil,
                            namespaces: try SolanaConnectTransport.namespaces(for: proposal, address: address), sessionProperties: nil,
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
