import AppKit
import FearlessWalletConnect
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import SolanaConnect
@testable import TonConnect
@testable import WalletPreviewSupport
@testable import WalletUI

/// The screen as a test sets it. Its window is offscreen and its app never active.
@MainActor
final class TestScreen {
    var state = ScreenState(windowIsVisible: false)
    private(set) var looks = 0

    var environment: @MainActor @Sendable (NSView) -> ScreenState {
        { [self] _ in
            looks += 1
            return state
        }
    }

    /// The probe looked again several times and changed nothing.
    func waitForLooks(_ count: Int = 3) async -> Bool {
        let before = looks
        return await waitUntil { self.looks >= before + count }
    }
}

/// Stops payments as the engine does: until the user has read the message about the earlier one.
actor StoppingEngine {
    private(set) var notice: EarlierTransferNotice?
    private(set) var submissions = 0
    private(set) var preparations = 0
    private(set) var read: [TransferReceipt] = []

    init(_ notice: EarlierTransferNotice?) { self.notice = notice }

    func stop(with notice: EarlierTransferNotice?) { self.notice = notice }

    func submit() throws {
        if let notice {
            if notice.receipts.count != notice.entries.count || !Set(notice.receipts).isSubset(of: read) {
                throw WalletError.earlierTransfer(notice)
            }
            self.notice = nil
        }
        submissions += 1
    }

    func prepared() { preparations += 1 }
    func acknowledge(_ receipts: [TransferReceipt]) { read += receipts }
}

struct StoppingTransfers: TransferServicing {
    let base: any TransferServicing
    let engine: StoppingEngine
    var updates: [TransferProgress] = [.signed, .broadcast(hash: "0xnew", explorerURL: nil), .included(blockHash: nil), .finalized]

    func validateRecipient(_ address: String, on chainID: ChainID) async -> RecipientValidation {
        await base.validateRecipient(address, on: chainID)
    }

    func prepare(_ request: TransferRequest) async -> TransferPreparation {
        await engine.prepared()
        return await base.prepare(request)
    }

    func submit(_: TransferRequest, approval _: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        try await engine.submit()
        return AsyncThrowingStream { continuation in
            for update in updates { continuation.yield(update) }
            continuation.finish()
        }
    }

    func acknowledge(_ receipts: [TransferReceipt]) async { await engine.acknowledge(receipts) }
}

struct StoppingSwaps: PolkaswapServicing {
    let engine: StoppingEngine

    func assets(refresh _: Bool) async throws -> [PolkaswapAsset] { PolkaswapAsset.builtIns }

    func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
        await engine.prepared()
        return PolkaswapQuote(id: UUID(), request: request, expectedOutput: amount("2", request.output.decimals),
                              minimumOutput: amount("1.99", request.output.decimals), networkFee: amount("0.01", 18),
                              expiresAt: .now.addingTimeInterval(90), dexID: 0)
    }

    func submit(_: PolkaswapQuote, approval _: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        try await engine.submit()
        return AsyncThrowingStream { continuation in
            for update in [TransferProgress.signed, .broadcast(hash: "0xnew", explorerURL: nil), .finalized] { continuation.yield(update) }
            continuation.finish()
        }
    }
}

struct StoppingWebsites: EVMWebsiteTransactionServicing, SolanaDAppSigning, TonAccountServicing {
    let engine: StoppingEngine
    /// What the network does to a request before it is reviewed, and after it was approved.
    var reviewError: (any Error)?
    var sendError: (any Error)?

    // MARK: EVM

    func prepare(fields _: [String: String], chainID: ChainID, address: String, walletID _: WalletID) async throws -> EVMWebsiteTransactionReview {
        if let reviewError { throw reviewError }
        await engine.prepared()
        return await .init(chainID: chainID, from: address, to: address, data: "0x", valueWei: "2", nonce: String(engine.preparations),
                           gasLimit: "21000", maxFeePerGasWei: "1", maxNetworkFeeWei: "21000", nativeSymbol: "ETH",
                           maxPriorityFeePerGasWei: nil, nativeDecimals: 18)
    }

    func execute(_: EVMWebsiteTransactionReview, walletID _: WalletID, approval _: UserApproval, broadcast _: Bool,
                 validate: @escaping @Sendable () async throws -> Void) async throws -> String {
        try await engine.submit()
        try await validate()
        if let sendError { throw sendError }
        return "0xnew"
    }

    // MARK: Solana

    func review(_: SolanaDAppPayload, address _: String) throws -> SolanaDAppReview {
        if let reviewError { throw reviewError }
        return .message("A payment")
    }

    func sign(_: SolanaDAppPayload, address _: String, walletID _: WalletID, approval _: UserApproval) async throws -> SolanaDAppSignature {
        try await engine.submit()
        return .init(signature: "new", transaction: "wire")
    }

    func signAndSend(_: SolanaDAppPayload, address _: String, walletID _: WalletID, approval _: UserApproval, review _: SolanaDAppReview,
                     validate: @escaping @Sendable () async throws -> Void) async throws -> SolanaDAppSignature {
        try await engine.submit()
        try await validate()
        if let sendError { throw sendError }
        return .init(signature: "new", transaction: "wire")
    }

    // MARK: TON

    func tonAccount(for _: WalletID) async throws -> TonWebsiteAccount { throw WalletError.unsupportedChain }

    func reviewTonTransaction(walletID _: WalletID, address: String, network: TonNetwork, requestID _: String,
                              parameters _: String) async throws -> TonWebsiteTransferReview {
        if let reviewError { throw reviewError }
        var review = TonWebsiteTransferReview(request: Data(), network: network, address: address, destination: address, nanoTON: "1", bounce: false, payload: nil,
                                              stateInit: nil, payloadHash: nil, stateInitHash: nil, expires: .max, seqno: 1, estimatedFee: 1, effects: [])
        review.comment = "Invoice 104857"
        return review
    }

    func sendTonTransaction(walletID _: WalletID, review _: TonWebsiteTransferReview, approval _: UserApproval) async throws -> TonWebsiteSubmission {
        try await engine.submit()
        if let sendError { throw sendError }
        return .init(boc: "AQ==", hash: "new")
    }

    // swiftlint:disable:next function_parameter_count
    func signTonProof(walletID _: WalletID, address _: String, domain _: String, payload _: String, timestamp _: UInt64,
                      approval _: UserApproval) async throws -> Data { throw WalletError.unsupportedChain }
}

/// The relay between a TON website and the wallet.
actor TestTonBridge: TonBridge {
    private(set) var replies: [Data] = []
    private var receive: (@Sendable (Data, String?) async throws -> Void)?

    func manifest(at _: URL) async throws -> Data { Data(#"{"url":"https://shop.example/app","name":"Shop"}"#.utf8) }

    func send(_ data: Data, channel _: TonChannel, topic: String, traceID _: UUID?) async throws {
        if topic == "sendTransaction" { replies.append(data) }
    }

    func listen(channel _: TonChannel, after _: String?, receive: @escaping @Sendable (Data, String?) async throws -> Void) async throws {
        self.receive = receive
        try await Task.sleep(for: .seconds(600))
    }

    func request(_ id: Int) async throws {
        while receive == nil { try await Task.sleep(for: .milliseconds(5)) }
        let data = try JSONSerialization.data(withJSONObject: ["id": String(id), "method": "sendTransaction", "params": ["{}"]])
        try await receive?(data, String(id))
    }
}

/// A connected website of each kind, over in-memory transports.
@MainActor
struct TestWebsites {
    let app: AppModel
    let connections: SolanaConnectModel
    let relay = WebsiteTestTransport()
    let ton: TonWebsitesModel
    let bridge = TestTonBridge()
    let wallet: Wallet
    let addresses: [Ecosystem: String]
    private let verification = VerifyContext(origin: "https://example.org", validation: .valid, verifyUrl: "")

    init(_ websites: StoppingWebsites) async throws {
        let base = PreviewWalletServices.make(scenario: .standard.instant())
        let services = WalletServices(
            vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes, balances: base.balances, prices: base.prices,
            transfers: StoppingTransfers(base: base.transfers, engine: websites.engine), activity: base.activity,
            solanaDApps: websites, evmTransactions: websites, tonAccounts: websites
        )
        connections = SolanaConnectModel(services: services, transport: relay)
        let transport = TonConnectTransport(bridge: bridge, store: InMemoryWalletConnectStore())
        ton = TonWebsitesModel(services: services, transport: transport)
        app = AppModel(services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0, connections: connections, tonWebsites: ton)
        await connections.vaultChanged(.unlocked)
        await app.handle(.unlocked)

        let evm = try await services.wallets.addWallet(name: "EVM", source: .seed(hex: String(repeating: "04", count: 32), ecosystem: .evm, options: .standard))
        let solana = try await services.wallets.addWallet(name: "Solana", source: .seed(hex: String(repeating: "03", count: 32), ecosystem: .solana, options: .standard))
        wallet = evm
        addresses = try await [.evm: services.wallets.address(of: evm.id, on: ChainID("eip155:1")),
                               .solana: services.wallets.address(of: solana.id, on: .solanaMainnet)]
        solanaWallet = solana

        let link = "tc://?v=2&id=" + String(repeating: "a", count: 64)
            + "&r=%7B%22manifestUrl%22%3A%22https%3A%2F%2Fshop.example%2Fmanifest.json%22%2C%22items%22%3A%5B%7B%22name%22%3A%22ton_addr%22%7D%5D%7D"
        let proposal = try await transport.prepare(TonConnectRequest.parse(link))
        try await transport.approve(proposal, walletID: evm.id, address: "0:" + String(repeating: "ab", count: 32),
                                    publicKey: String(repeating: "cd", count: 32), stateInit: "AQ==")
    }

    private let solanaWallet: Wallet

    /// Connects the website to one account and hands over its request.
    func request(_ method: String, id: Int64 = 1) async throws -> WebsitePrompt? {
        let isSolana = method.hasPrefix("solana")
        let chain = try #require(Blockchain(isSolana ? WebsiteNetworks.solanaMainnet : "eip155:1"))
        let peer = AppMetadata(name: "Test site", description: "", url: "https://example.org", icons: [])
        if connections.sessions.isEmpty {
            relay.onEvent?(.sessionProposal(Session.Proposal(
                id: 17, pairingTopic: "pair", proposer: peer,
                requiredNamespaces: [chain.namespace: .init(chains: [chain], methods: [method], events: [])],
                optionalNamespaces: nil, sessionProperties: nil, expiryDate: .distantFuture
            ), verification))
            let connect = try #require(connections.prompts.first)
            await connections.approve(connect, walletID: isSolana ? solanaWallet.id : wallet.id, addresses: addresses(isSolana))
        }
        let address = try #require(addresses[isSolana ? .solana : .evm])
        let params = isSolana ? AnyCodable(["transaction": "wire"]) : AnyCodable([["from": address, "to": address]])
        let answers = relay.answers.count
        relay.onEvent?(.sessionRequest(Request(id: id, topic: "session", method: method, params: params, chainId: chain), verification))
        #expect(await waitUntil { !connections.prompts.isEmpty || relay.answers.count > answers })
        return connections.prompts.first
    }

    func approve(_ prompt: WebsitePrompt) async {
        let isSolana = isSolana(prompt)
        await connections.approve(prompt, walletID: isSolana ? solanaWallet.id : wallet.id, addresses: addresses(isSolana),
                                  approval: .password("fixture"))
    }

    private func addresses(_ solana: Bool) -> [Ecosystem: String] { addresses.filter { $0.key == (solana ? .solana : .evm) } }

    private func isSolana(_ prompt: WebsitePrompt) -> Bool {
        if case let .sign(request, _, _, _, _) = prompt { request.method.hasPrefix("solana") } else { false }
    }
}

extension EarlierTransferNotice {
    static func example(_ state: State, hash: String = "0x" + String(repeating: "ab", count: 32), on chain: ChainID) -> Self {
        .init(chainID: chain, entries: [.init(hash: hash, state: state)])
    }
}
