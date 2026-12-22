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
        let signIn = "example.org wants you to sign in with your Ethereum account:\n\(address)\n\n\nURI: https://example.org/auth\nVersion: 1\nChain ID: 1\nNonce: nonce1234\nIssued At: 2025-01-01T00:00:00Z"
        let encoded = "0x" + signIn.utf8.map { String(format: "%02x", $0) }.joined()
        let login = Request(id: 10, topic: "session", method: "personal_sign", params: AnyCodable([encoded, address]), chainId: chain)
        relay.onEvent?(.sessionRequest(login, .init(origin: peer.url, validation: .unknown, verifyUrl: "")))
        await Task.yield()
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(relay.answers.last, .error(.init(code: 4100, message: "The sign-in domain must match the website verified by WalletConnect.")))
        relay.onEvent?(.sessionRequest(login, verification))
        let loginPrompt = try XCTUnwrap(model.prompts.first)
        await model.approve(loginPrompt, walletID: wallet.id, addresses: addresses, approval: .password("fixture"))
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

    func testEVMTransactionWaitsForUnlockAndRequiresTheGrantedWalletAtSubmission() async throws {
        let base = PreviewWalletServices.make(scenario: .standard.instant())
        let service = ExampleTransactionService()
        let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                      balances: base.balances, prices: base.prices, transfers: base.transfers,
                                      activity: base.activity, evmTransactions: service)
        let wallet = try await services.wallets.addWallet(name: "Transaction review", source: .seed(hex: String(repeating: "04", count: 32), ecosystem: .evm, options: .standard))
        let relay = WebsiteTestTransport()
        let model = SolanaConnectModel(services: services, transport: relay)
        await model.vaultChanged(.unlocked)
        let addresses = try await model.addresses(for: wallet)
        let address = try XCTUnwrap(addresses[.evm])
        let chain = try XCTUnwrap(Blockchain("eip155:1"))
        let proposal = Session.Proposal(id: 17, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["eip155": .init(chains: [chain], methods: ["eth_sendTransaction"], events: [])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: .distantFuture)
        relay.onEvent?(.sessionProposal(proposal, verification))
        let connect = try XCTUnwrap(model.prompts.first)
        await model.approve(connect, walletID: wallet.id, addresses: addresses)
        let params = AnyCodable([["from": address, "to": address]])
        func request(_ id: Int64, method: String = "eth_sendTransaction") -> Request {
            Request(id: id, topic: "session", method: method, params: params, chainId: chain)
        }
        func waitForReview() async throws -> WebsitePrompt {
            for _ in 0..<100 {
                if let prompt = model.prompts.first { return prompt }
                try await Task.sleep(for: .milliseconds(10))
            }
            return try XCTUnwrap(model.prompts.first)
        }
        await model.vaultChanged(.locked)
        relay.onEvent?(.sessionRequest(request(1), verification))
        XCTAssertTrue(model.prompts.isEmpty)
        await model.vaultChanged(.unlocked)
        let first = try await waitForReview()
        guard case let .sign(_, _, _, granted, .ethereumTransaction(review, details)) = first else { return XCTFail("Expected transaction details") }
        XCTAssertEqual(review.from, granted)
        XCTAssertEqual(details.title, "Send native currency")
        await model.approve(first, walletID: wallet.id, addresses: addresses)
        await model.approve(first, walletID: wallet.id, addresses: addresses, approval: .password("wrong"))
        XCTAssertTrue(relay.answers.isEmpty)
        await model.decline(first)
        XCTAssertEqual(relay.answers.count, 1)
        let n = await service.submissions
        XCTAssertEqual(n, 0)

        relay.onEvent?(.sessionRequest(request(2), verification))
        let second = try await waitForReview()
        await model.approve(second, walletID: wallet.id, addresses: addresses, approval: .password("fixture"))
        await model.approve(second, walletID: wallet.id, addresses: addresses, approval: .password("fixture"))
        XCTAssertEqual(relay.answers.last, .response(AnyCodable("0xaccepted")))
        let count = await service.submissions
        XCTAssertEqual(count, 1)
        relay.onEvent?(.sessionRequest(request(3, method: "eth_signTransaction"), verification))
        await Task.yield()
        XCTAssertTrue(model.prompts.isEmpty)
        XCTAssertEqual(relay.answers.last, .error(.invalidRequest))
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
        let chain = try XCTUnwrap(Blockchain(WebsiteNetworks.solanaMainnet))
        let methods = ["solana_signTransaction", "solana_signAllTransactions", "solana_signAndSendTransaction"]
        let proposal = Session.Proposal(id: 1, pairingTopic: "pair", proposer: peer,
                                       requiredNamespaces: ["solana": .init(chains: [chain], methods: Set(methods), events: [])],
                                       optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
        relay.onEvent?(.sessionProposal(proposal, verification))
        let connect = try XCTUnwrap(model.prompts.first)
        await model.approve(connect, walletID: wallet.id, addresses: [.solana: address])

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
        guard case let .sign(_, _, _, _, .solana(operations)) = batch else { return XCTFail("Expected batch") }
        XCTAssertEqual(operations.map(\.review), [.message("one"), .message("two")])
        XCTAssertTrue(relay.answers.isEmpty)
        await model.approve(batch, walletID: wallet.id, addresses: [.solana: address], approval: .password("fixture"))
        XCTAssertEqual(relay.answers, [.response(AnyCodable(["transactions": ["signed-one", "signed-two"]]))])

        request(methods[1], AnyCodable(["transactions": ["one", "unreviewable"]]))
        try await waitFor { relay.answers.count == 2 }
        XCTAssertTrue(model.prompts.isEmpty)
        guard case .error = relay.answers.last else { return XCTFail("Expected rejection of entire batch") }

        request(methods[2], AnyCodable(["transaction": "one"]))
        try await waitFor { !model.prompts.isEmpty }
        let send = try XCTUnwrap(model.prompts.first)
        await model.approve(send, walletID: wallet.id, addresses: [.solana: address], approval: .password("wrong"))
        XCTAssertEqual(relay.answers.count, 2)
        await model.approve(send, walletID: wallet.id, addresses: [.solana: address], approval: .password("fixture"))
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

struct ExampleEVMSigner: EVMDAppSigning {
    func review(message: String) throws -> String {
        var bytes = [UInt8]()
        var hex = message.dropFirst(2)
        while hex.count >= 2, let byte = UInt8(hex.prefix(2), radix: 16) {
            bytes.append(byte)
            hex = hex.dropFirst(2)
        }
        guard hex.isEmpty, let text = String(bytes: bytes, encoding: .utf8) else { throw WalletError.transferRejected("Unexpected message") }
        return text
    }
    func sign(message: String, address: String, walletID: WalletID, approval: UserApproval) async throws -> String {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        return "0xsigned"
    }
}

private actor ExampleTransactionService: EVMWebsiteTransactionServicing {
    var submissions = 0

    func prepare(fields: [String: String], chainID: ChainID, address: String, walletID: WalletID) async throws -> EVMWebsiteTransactionReview {
        .init(chainID: chainID, from: address, to: address, data: "0x", valueWei: "2", nonce: "0", gasLimit: "21000",
              maxFeePerGasWei: "1", maxNetworkFeeWei: "21000", nativeSymbol: "ETH", maxPriorityFeePerGasWei: nil, nativeDecimals: 18)
    }

    func execute(_ review: EVMWebsiteTransactionReview, walletID: WalletID, approval: UserApproval, broadcast: Bool,
                 validate: @escaping @Sendable () async throws -> Void) async throws -> String {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        try await validate()
        submissions += 1
        return "0xaccepted"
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
    func signAndSend(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview,
                     validate: @escaping @Sendable () async throws -> Void) async throws -> SolanaDAppSignature {
        let signed = try await sign(payload, address: address, walletID: walletID, approval: approval)
        try await validate()
        return .init(signature: "network-txid", transaction: signed.transaction)
    }
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature {
        guard approval == .password("fixture") else { throw WalletError.wrongPassword }
        if case let .transaction(wire) = payload { return .init(signature: "approved", transaction: "signed-" + wire) }
        return .init(signature: "approved")
    }
}

@MainActor
final class WebsiteTestTransport: ConnectionTransport {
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
