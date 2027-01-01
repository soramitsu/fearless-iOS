import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

/// Reads public mainnet accounts through the app's own code. Nothing is signed and nothing is submitted:
/// the TON test runs are unsigned messages that only a simulation accepts.
/// Opt in with FEARLESS_LIVE_ACCOUNTS=1.
final class PublicAccountLiveTests: XCTestCase {
    /// Lets every other host through, so that failover meets the real services.
    private final class Refusal: URLProtocol {
        static let hosts = Locked(Set<String>())
        override class func canInit(with request: URLRequest) -> Bool { hosts.value.contains(request.url?.host ?? "") }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
        override func stopLoading() {}
    }

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var session: URLSession!
    private var store: EngineStore!
    private var network: NetworkServices!
    private let solanaOwner = "86xCnPeV69n6t3DnyGvkKobf9FdN2H9oiVDdaMpo2MMY"
    private let tonOwner = "0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8"

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_ACCOUNTS"] == "1", "Reading public mainnet accounts is opt-in.")
        start(without: [])
    }

    override func tearDownWithError() throws { Refusal.hosts.mutate { $0 = [] }; try removeStorage(directory) }

    private func start(without hosts: Set<String>) {
        Refusal.hosts.mutate { $0 = hosts }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Refusal.self] + (config.protocolClasses ?? [])
        session = URLSession(configuration: config)
        store = EngineStore(configuration: .init(storageDirectory: directory.appendingPathComponent(UUID().uuidString), keychainService: directory.lastPathComponent, urlSession: session))
        network = NetworkServices(store: store, session: session)
    }

    private func summary(_ held: HeldTokens) -> String {
        let nonzero = held.balances.values.filter { !$0.total.isZero }
        return "\(held.assets.count) tokens, \(nonzero.count) with an amount, \(nonzero.filter(\.isCurrent).count) current, problem: \(held.problem?.localizedDescription ?? "none")"
    }

    func testSolanaTokensWithEachListingServiceInTurn() async throws {
        let listed = try Catalog.chain(.solanaMainnet).assets
        var usdc: [String?] = [], counts: [Int] = []
        for (name, down) in [("all services", []), ("first node down", ["api.mainnet-beta.solana.com"]),
                             ("only Jupiter lists", ["api.mainnet-beta.solana.com", "moltnode.ag"])] as [(String, Set<String>)] {
            start(without: down)
            let assets = await Catalog().assets().filter { asset in asset.chainID == .solanaMainnet && !asset.id.isNative && listed.contains { $0.key == asset.id.key } }
            let held = await network.solanaHeldTokens(solanaOwner, listed: assets)
            print("LIVE Solana, \(name): " + summary(held))
            // Jupiter leaves accounts out, so the app has to say that some tokens may be missing.
            XCTAssertEqual(held.problem?.localizedDescription.contains("some may be missing"), down.contains("moltnode.ag") ? true : nil, name)
            // This account holds USDC, so a zero would be a failed read shown as an empty balance.
            for shown in held.balances.values where shown.assetID.key.hasSuffix("EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v") { XCTAssertFalse(shown.total.isZero, name) }
            usdc.append(held.balances[AssetID(chainID: .solanaMainnet, key: "spl:EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v")]?.total.units)
            counts.append(held.balances.count)
        }
        XCTAssertNotNil(usdc[0] ?? nil)
        XCTAssertGreaterThan(counts[0], 100)
        XCTAssertGreaterThan(counts[1], 100)
    }

    func testSolanaHistoryOfAPublicAccount() async throws {
        let chain = try Catalog.chain(.solanaMainnet)
        let page = try await network.solanaHistory(chain, wallet: WalletID(), address: solanaOwner, assets: nil, after: nil, limit: 10)
        let items = page.rows.compactMap(\.item)
        print("LIVE Solana history: \(items.count) rows, " + items.prefix(5).map { "\($0.direction) \($0.amount.plainString) \($0.assetSymbol ?? $0.assetID.key)" }.joined(separator: "; "))
        XCTAssertFalse(page.rows.isEmpty)
    }

    func testTonBalancesTokensAndHistory() async throws {
        let node = await network.tonNode(.mainnet), shown = try TonSwift.Address.parse(raw: tonOwner).toString(testOnly: false, bounceable: false)
        let service = await store.tonGateway.indexerServesMainnet(session: session)
        print("LIVE ti.soramitsu.io serves mainnet: \(service)")
        let funds = try await node.funds(shown)
        print("LIVE Toncoin: \(funds.total)")
        XCTAssertGreaterThan(funds.total, 0)
        let assets = await Catalog().assets().filter { $0.chainID == TonNetwork.mainnet.chainID }
        let held = await network.tonHeldTokens(shown, listed: assets)
        print("LIVE TON tokens: " + summary(held) + ", " + held.assets.prefix(6).map { "\($0.symbol) \(held.balances[$0.id]?.total.plainString ?? "-") \($0.trust)" }.joined(separator: "; "))
        XCTAssertNil(held.problem)
        XCTAssertGreaterThan(held.assets.count, 50)
        XCTAssertEqual(Set(held.assets.map(\.trust)), [.verified, .unverified, .flagged])
        let chain = try Catalog.chain(TonNetwork.mainnet.chainID), wallet = WalletID()
        let first = try await node.history(chain, wallet: wallet, address: shown, after: nil, limit: 10)
        let last = try XCTUnwrap(first.rows.last?.key), second = try await node.history(chain, wallet: wallet, address: shown, after: last, limit: 10)
        XCTAssertEqual(first.rows.count, 10)
        XCTAssertTrue(Set(first.rows.map(\.key.id)).isDisjoint(with: second.rows.map(\.key.id)))
        for item in (first.rows + second.rows).compactMap(\.item) {
            print("LIVE TON history: \(item.direction) \(item.amount.plainString) \(item.assetSymbol ?? item.assetID.key) \(item.title ?? "") comment: \(item.comment != nil)")
        }
    }

    /// What the review of a payment asks the network, for a public wallet that holds Toncoin and USD₮.
    func testUnsignedTonPaymentsAreSimulated() async throws {
        let node = await network.tonNode(.mainnet), sender = "0:1cccebbe0e89b96432673390a7c23465d1e137985b16ab1f5ea4b56017fec02e"
        struct Key: Decodable { let public_key: String }
        let found = try await JSONDecoder().decode(Key.self, from: node.fetch("accounts/\(sender)/publickey"))
        let key = try Data(hexStringSSF: found.public_key)
        XCTAssertEqual(try WalletV4R2(publicKey: key).address().toRaw(), sender)
        let now = UInt64(Date().timeIntervalSince1970), sequence = try await node.sequence(of: sender)
        func run(_ request: TonTransferTransactionRequest) async throws -> TonNode.Trace {
            let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(request: request, publicKey: key, now: now)
            return try await JSONDecoder().decode(TonNode.Trace.self, from: node.fetch("traces/emulate", boc: unsigned.bocBase64, simulation: true))
        }
        let friendly = try TonSwift.Address.parse(raw: tonOwner).toString(testOnly: false, bounceable: false)
        let coin = TonTransferTransactionRequest(network: .mainnet, senderAddress: sender, recipientAddress: friendly, amountNanotons: "10000000", sequenceNumber: UInt64(sequence),
                                                 includeStateInit: false, validUntil: now + 300, bounce: false, comment: "Test run")
        let coinFee = try await node.check(run(coin), sender: sender, recipient: tonOwner, value: 10_000_000, bounce: false, signedHash: nil)
        print("LIVE Toncoin test run with a comment: fee \(coinFee.plainString)")
        let wallet = try await node.jettonWallet(of: sender, master: TonVerifiedJettons.tether)
        let holding = try await node.holding(sender, master: TonVerifiedJettons.tether)
        XCTAssertEqual(holding?.wallet_address.address, wallet)
        for attached in TonJettonPayment.attachments {
            let request = try TonJettonPayment.request(master: TonVerifiedJettons.tether, wallet: wallet, publicKey: key, sender: sender, recipient: tonOwner, units: "1000000",
                                                       attached: attached, comment: "Test run", sequence: sequence, includeStateInit: false, validUntil: now + 300)
            let fee = try await node.checkJetton(run(request), sender: sender, recipient: tonOwner, units: "1000000", from: wallet, signedHash: nil)
            print("LIVE USD₮ test run with \(attached) nanotons attached: cost \(fee.plainString) TON")
            XCTAssertLessThan(try XCTUnwrap(UInt64(fee.units)), 50_000_000)
        }
    }

    /// The published BIP39 test phrase. Its accounts are public and have a long history.
    /// mempool.space refuses a client after about 21 quick requests, so it cannot list a whole wallet and is asked for one payment only.
    func testBitcoinOfThePublishedTestPhraseAndOnePaymentFromTheBackup() async throws {
        let password = "Public-Test-Password-2026", id = BitcoinNetworkService.assetID
        var hashes: [String] = []
        for down in [[], ["mempool.space"]] as [Set<String>] {
            start(without: down)
            try await store.initialize(password: password)
            let wallet = try await store.addWallet(name: "Published vector", source: .mnemonic(words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard)).id
            let began = ContinuousClock.now, balances = await network.balances(of: wallet, assets: [id])
            let balance = try XCTUnwrap(balances[id]).get()
            let history = try await network.activity(of: wallet, assets: [id], before: nil, limit: 5)
            print("LIVE Bitcoin without \(down): \(balance.total.plainString) BTC, \(history.items.count) rows, \(ContinuousClock.now - began)")
            XCTAssertEqual(history.items.count, 5)
            hashes += history.items.compactMap(\.hash)
            try await store.eraseAllData()
        }
        start(without: ["blockstream.info"])
        let hash = try XCTUnwrap(hashes.first), payment = try await BitcoinIndexer(session: session).transaction(hash)
        XCTAssertEqual(payment?.txid, hash)
        XCTAssertEqual(payment?.status.confirmed, true)
    }
}
