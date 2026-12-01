import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// A Subsquid history indexer over fixed rows per network. It answers the
/// engine's keyset query like the relay indexers: the account's rows ordered
/// by timestamp, then id, both descending, after the boundary, up to the limit.
/// Hash lookups and every other host fail, so only paging resolves a record.
private final class Fix101Indexer: @unchecked Sendable {
    struct Row {
        let id: String
        let timestamp: Int64
        var from = "elsewhere"
        var to = "elsewhere"
        var amount = "100"
        var fee: String?
        var hash: String?
    }

    struct Request {
        let chain: String
        let variables: [String: Any]
    }

    private let lock = NSLock()
    private var rows: [String: [Row]] = [:]
    private var failing: Set<String> = []
    private var log: [Request] = []
    private let names: [String: String]

    init() {
        var names: [String: String] = [:]
        for network in Catalog.networks {
            if let url = network.history?.url { names[url] = network.name }
        }
        self.names = names
    }

    func set(_ chain: String, _ value: [Row]) {
        lock.withLock { rows[chain] = value }
    }

    func setFailing(_ chain: String, _ fails: Bool) {
        lock.withLock { if fails { failing.insert(chain) } else { failing.remove(chain) } }
    }

    var requests: [Request] { lock.withLock { log } }
    func clearRequests() { lock.withLock { log = [] } }

    func respond(_ request: URLRequest) throws -> Any {
        let unavailable = EngineStubURLProtocol.Response(status: 503, body: ["errors": [["message": "unavailable"]]])
        if request.url?.host == "pi.soramitsu.io" {
            lock.withLock { log.append(Request(chain: "SORA 2", variables: [:])) }
            return SoraHistoryFixture.emptyPi
        }
        if request.url?.host == "sorametrics.org" { return ["data": []] as [String: [String]] }
        if request.url?.host == "explorers.api.live.ledger.com" { return ["data": []] as [String: [String]] }
        if request.url?.host?.hasSuffix(".blockscout.com") == true { return ["items": []] as [String: [String]] }
        guard let chain = request.url.flatMap({ names[$0.absoluteString] }) else { return unavailable }
        let body = try EngineStubURLProtocol.body(request)
        let variables = body["variables"] as? [String: Any] ?? [:]
        return lock.withLock { () -> Any in
            log.append(Request(chain: chain, variables: variables))
            if failing.contains(chain) || variables["hash"] != nil { return unavailable }
            let limit = variables["limit"] as? Int ?? 0
            var result = (rows[chain] ?? []).sorted { ($0.timestamp, $0.id) > ($1.timestamp, $1.id) }
            if let before = variables["before"] as? Int64 ?? (variables["before"] as? Int).map(Int64.init) {
                let beforeID = variables["beforeID"] as? String ?? ""
                result = result.filter { $0.timestamp < before || ($0.timestamp == before && $0.id < beforeID) }
            }
            let elements: [[String: Any]] = result.prefix(limit).map { row in
                var transfer: [String: Any] = ["from": row.from, "to": row.to, "amount": row.amount]
                transfer["fee"] = row.fee
                var element: [String: Any] = ["id": row.id, "timestamp": row.timestamp, "success": true, "transfer": transfer]
                element["extrinsicHash"] = row.hash
                return element
            }
            if request.url?.host?.hasSuffix(".novasama-tech.org") == true {
                return ["data": ["historyElements": ["nodes": elements]]]
            }
            return ["data": ["historyElements": elements]]
        }
    }
}

/// 1.0.1 release fixes in history paging: local transfers that change between
/// pages, networks that added nothing to a page, wallets that share an account,
/// and networks without a history feed the engine can read.
final class Fix101ActivityPagingTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: EngineStore!
    var network: NetworkServices!
    private let indexer = Fix101Indexer()
    var wallet: WalletID!
    var dot: ChainID!
    var ksm: ChainID!
    let eth = ChainID("eip155:1")
    var dotAddress = ""
    var ksmAddress = ""
    let recipient = "14ScPaB87Aj2upYK8wHjyEbqosuvur2NbSy7x7F1s3VmCfdL"

    override func setUp() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: cfg)
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: session))
        network = NetworkServices(store: store, session: session)
        let indexer = indexer
        EngineStubURLProtocol.install { try indexer.respond($0) }
        wallet = try await store.addWallet(name: "Public relay account", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur", evmAddress: nil
        )).id
        dot = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot" }?.id)
        ksm = try XCTUnwrap(Catalog.networks.first { $0.name == "Kusama" }?.id)
        dotAddress = try await store.address(of: wallet, on: dot)
        ksmAddress = try await store.address(of: wallet, on: ksm)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func incoming(_ id: String, _ timestamp: Int64, on chain: String = "Polkadot") -> Fix101Indexer.Row {
        Fix101Indexer.Row(id: id, timestamp: timestamp, to: chain == "Polkadot" ? dotAddress : ksmAddress)
    }

    /// The indexer row of a transfer this wallet sent.
    private func sentRow(_ id: String, _ timestamp: Int64, hash: String, fee: String? = nil) -> Fix101Indexer.Row {
        Fix101Indexer.Row(id: id, timestamp: timestamp, from: dotAddress, to: recipient, fee: fee, hash: hash)
    }

    /// A transfer sent from this Mac, as `submit` records it.
    private func sent(
        _ hash: String,
        at seconds: TimeInterval,
        from walletID: WalletID? = nil,
        on chain: ChainID? = nil,
        status: ActivityStatus = .pending
    ) throws -> ActivityItem {
        let chain: ChainID = chain ?? dot!
        return try ActivityItem(
            id: chain.rawValue + "/" + hash,
            walletID: walletID ?? wallet!,
            assetID: .native(chain),
            direction: .outgoing,
            counterparty: chain == eth ? "0x" + String(repeating: "35", count: 20) : recipient,
            amount: XCTUnwrap(TokenAmount(units: "100", decimals: chain == eth ? 18 : 10)),
            fee: nil,
            timestamp: Date(timeIntervalSince1970: seconds),
            status: status,
            hash: hash,
            explorerURL: nil
        )
    }

    private func ids(_ page: ActivityPage) -> [String] {
        page.items.map { String($0.id.split(separator: "/").last ?? "") }
    }

    /// What the Activity table shows after these pages: each id once, the copy
    /// from the latest page replacing earlier ones (`ActivityStore.merge`).
    private func shown(_ pages: [ActivityPage]) -> [ActivityItem] {
        var latest: [String: ActivityItem] = [:]
        var order: [String] = []
        for item in pages.flatMap(\.items) {
            if latest[item.id] == nil { order.append(item.id) }
            latest[item.id] = item
        }
        return order.compactMap { latest[$0] }.sorted { $0.timestamp > $1.timestamp }
    }

    // MARK: #7 local transfers that change between pages

    func testALaterPageCarriesALocalTransferThatTurnedFinalAfterTheFirstPage() async throws {
        let local = try sent("0xbeef", at: 1_000)
        try await store.record(local)
        indexer.set("Polkadot", [incoming("p300", 300), incoming("p200", 200), sentRow("p100", 100, hash: "0xBEEF", fee: "7")])
        let first = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 2)
        XCTAssertEqual(first.items.map(\.id), [local.id, dot.rawValue + "/p300", dot.rawValue + "/p200"])
        XCTAssertEqual(first.items.first?.status, .pending)

        // Background tracking finalizes the send while the first page is on screen.
        let tracked = try await store.update(local, status: .success, actualFee: TokenAmount(units: "9", decimals: 10))
        XCTAssertEqual(tracked?.status, .success)

        let second = try await network.activity(of: wallet, assets: [.native(dot)], before: first.nextCursor, limit: 2)
        let copy = try XCTUnwrap(second.items.first { $0.id == local.id }, "the page that meets the row must carry the final record")
        XCTAssertEqual(copy.status, .success)
        XCTAssertEqual(copy.fee?.units, "9", "a final record keeps its tracked fee")
        XCTAssertFalse(second.items.contains { $0.id == dot.rawValue + "/p100" }, "the row is never its own entry")
        XCTAssertNil(second.nextCursor)
        XCTAssertEqual(shown([first, second]).filter { $0.hash?.lowercased() == "0xbeef" }.map(\.status), [.success])
    }

    func testALaterPageCarriesAFinalLocalTransferRecordedAfterTheFirstPage() async throws {
        indexer.set("Polkadot", [incoming("p300", 300), incoming("p200", 200), sentRow("p100", 100, hash: "0xCAFE")])
        let first = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 2)
        XCTAssertEqual(ids(first), ["p300", "p200"])

        // Recorded and finalized after the first page was read: the table has never seen it.
        let local = try sent("0xcafe", at: 100)
        try await store.record(local)
        try await store.update(local, status: .success)

        let second = try await network.activity(of: wallet, assets: [.native(dot)], before: first.nextCursor, limit: 2)
        XCTAssertEqual(second.items.map(\.id), [local.id])
        XCTAssertEqual(second.items.first?.status, .success)
        XCTAssertEqual(shown([first, second]).map(\.id), [dot.rawValue + "/p300", dot.rawValue + "/p200", local.id])
    }

    func testEveryPageCarriesTheCurrentStateOfLocalTransfers() async throws {
        // The transfer's row is newer than the first page's boundary, so no later page meets it.
        let local = try sent("0xf00d", at: 1_000)
        try await store.record(local)
        indexer.set("Polkadot", [incoming("p300", 300), incoming("p200", 200), incoming("p100", 100)])
        let first = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 2)
        XCTAssertEqual(first.items.first?.status, .pending)
        try await store.update(local, status: .failed)

        let second = try await network.activity(of: wallet, assets: [.native(dot)], before: first.nextCursor, limit: 2)
        XCTAssertEqual(Set(second.items.map(\.id)), [local.id, dot.rawValue + "/p100"])
        let table = shown([first, second])
        XCTAssertEqual(table.map(\.id), [local.id, dot.rawValue + "/p300", dot.rawValue + "/p200", dot.rawValue + "/p100"])
        XCTAssertEqual(table.first?.status, .failed)
    }

    // MARK: #8 networks that added nothing to a page

    func testANetworkThatAddedNothingToThePageNeverReturnsNewerRowsLater() async throws {
        indexer.set("Polkadot", [incoming("p100", 100)])
        indexer.set("Kusama", [incoming("k80", 80, on: "Kusama")])
        let assets: [AssetID] = [.native(dot), .native(ksm)]
        let first = try await network.activity(of: wallet, assets: assets, before: nil, limit: 1)
        XCTAssertEqual(ids(first), ["p100"])

        // Kusama indexes a transfer newer than the whole first page.
        indexer.set("Kusama", [incoming("k110", 110, on: "Kusama"), incoming("k80", 80, on: "Kusama")])
        indexer.clearRequests()
        let second = try await network.activity(of: wallet, assets: assets, before: first.nextCursor, limit: 1)
        XCTAssertEqual(ids(second), ["k80"], "a newer row waits for Refresh instead of following older pages")
        XCTAssertNil(second.nextCursor)
        let kusama = try XCTUnwrap(indexer.requests.first { $0.chain == "Kusama" })
        XCTAssertEqual(kusama.variables["before"] as? Int, 81, "Kusama continues at its first-page head, inclusive")
        XCTAssertEqual(indexer.requests.map(\.chain), ["Kusama"])

        let refreshed = try await network.activity(of: wallet, assets: assets, before: nil, limit: 1)
        XCTAssertEqual(ids(refreshed), ["k110"])
    }

    func testANetworkHeldBackByTheCutStartsItsNextPageAtItsHead() async throws {
        // Polkadot has more rows than the page; Kusama's newest row is older than Polkadot's oldest returned row.
        indexer.set("Polkadot", [incoming("p300", 300), incoming("p290", 290), incoming("p280", 280)])
        indexer.set("Kusama", [incoming("k50", 50, on: "Kusama"), incoming("k40", 40, on: "Kusama")])
        let assets: [AssetID] = [.native(dot), .native(ksm)]
        let first = try await network.activity(of: wallet, assets: assets, before: nil, limit: 1)
        XCTAssertEqual(ids(first), ["p300"])
        indexer.set("Kusama", [incoming("k500", 500, on: "Kusama"), incoming("k50", 50, on: "Kusama"), incoming("k40", 40, on: "Kusama")])
        var pages = [first]
        var cursor = first.nextCursor
        while let next = cursor, pages.count < 10 {
            let page = try await network.activity(of: wallet, assets: assets, before: next, limit: 1)
            pages.append(page)
            cursor = page.nextCursor
        }
        XCTAssertEqual(pages.flatMap(ids), ["p300", "p290", "p280", "k50", "k40"])
    }

    // MARK: #9 wallets that share an account

    func testWalletsSharingAnEthereumAccountShowEachOthersTransfersSentFromThisMac() async throws {
        let shared = "0x" + String(repeating: "11", count: 20)
        let variantB = try await store.addWallet(name: "Variant B", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur", evmAddress: shared
        )).id
        let variantA = try await store.addWallet(name: "Variant A", source: .watchOnly(substrateAddress: recipient, evmAddress: shared)).id
        let stranger = try await store.addWallet(name: "Other", source: .watchOnly(
            substrateAddress: nil, evmAddress: "0x" + String(repeating: "22", count: 20)
        )).id
        let ethSend = try sent("0xe1", at: 2_000, from: variantA, on: eth, status: .success)
        let dotSend = try sent("0xd1", at: 1_900, from: variantA, status: .success)
        try await store.record(ethSend)
        try await store.record(dotSend)

        let inB = try await network.activity(of: variantB, assets: nil, before: nil, limit: 10)
        XCTAssertEqual(inB.items.map(\.id), [ethSend.id], "B shares A's Ethereum account, not its Polkadot account")
        XCTAssertEqual(inB.items.first?.walletID, variantA, "the record keeps the wallet that sent it")
        let inA = try await network.activity(of: variantA, assets: nil, before: nil, limit: 10)
        XCTAssertEqual(inA.items.map(\.id), [ethSend.id, dotSend.id])
        let inStranger = try await network.activity(of: stranger, assets: nil, before: nil, limit: 10)
        XCTAssertTrue(inStranger.items.isEmpty)
        let filtered = try await network.activity(of: variantB, assets: [.native(dot)], before: nil, limit: 10)
        XCTAssertTrue(filtered.items.isEmpty)

        // The base wallet watches B's Polkadot account: B's Polkadot sends show there too.
        let bSend = try sent("0xd2", at: 1_800, from: variantB, status: .success)
        try await store.record(bSend)
        let inBase = try await network.activity(of: wallet, assets: nil, before: nil, limit: 10)
        XCTAssertEqual(inBase.items.map(\.id), [bSend.id])

        let stored = try await store.localTransfers().map(\.item)
        XCTAssertEqual(stored.map(\.walletID), [variantA, variantA, variantB], "the stored records are unchanged")
    }

    func testALocalRecordWrittenBy100ShowsInEveryWalletWithItsSenderAccount() async throws {
        let shared = "0x" + String(repeating: "11", count: 20)
        // B first: a wallet holding only an account that another wallet holds is a duplicate.
        let variantB = try await store.addWallet(name: "Variant B", source: .watchOnly(substrateAddress: nil, evmAddress: shared)).id
        let variantA = try await store.addWallet(name: "Variant A", source: .watchOnly(substrateAddress: recipient, evmAddress: shared)).id
        // activity.json as 1.0.0 wrote it: ActivityItem's fields, no sender, a pending EVM send without mortality.
        let legacy = """
        [{"id":"eip155:1/0xe100","walletID":{"rawValue":"\(variantA.rawValue.uuidString)"},\
        "assetID":{"chainID":"eip155:1","key":"native"},"direction":"outgoing",\
        "counterparty":"0x3535353535353535353535353535353535353535","amount":{"units":"100","decimals":18},\
        "fee":{"units":"21000000000000","decimals":18},"timestamp":785000000,"status":"success",\
        "hash":"0xe100","explorerURL":"https:\\/\\/etherscan.io\\/tx\\/0xe100"}]
        """
        try EngineFiles(directory: directory).write(Data(legacy.utf8), to: "activity.json")

        let inB = try await network.activity(of: variantB, assets: [.native(eth)], before: nil, limit: 10)
        XCTAssertEqual(inB.items.map(\.id), ["eip155:1/0xe100"])
        XCTAssertEqual(inB.items.first?.walletID, variantA)
        XCTAssertEqual(inB.items.first?.fee?.units, "21000000000000")
        let records = try await store.localTransfers()
        XCTAssertEqual(records.map(\.item.walletID), [variantA])
        XCTAssertNil(records.first?.mortality)
        let bytes = try XCTUnwrap(EngineFiles(directory: directory).contents(of: "activity.json"))
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), legacy, "reading never rewrites the 1.0.0 file")
    }

    // MARK: history feed availability

    func testIndexedNetworksReportFailedFeedsAndRetainLocalActivity() async throws {
        let both = try await store.addWallet(name: "Both", source: .watchOnly(
            substrateAddress: recipient, evmAddress: "0x" + String(repeating: "11", count: 20)
        )).id
        let ethSend = try sent("0xe2", at: 2_000, from: both, on: eth, status: .success)
        try await store.record(ethSend)
        indexer.setFailing("Kusama", true)
        let page = try await network.activity(of: both, assets: nil, before: nil, limit: 10)

        XCTAssertTrue(Catalog.networks.allSatisfy(NetworkServices.readsHistory))
        XCTAssertEqual(Set(page.unavailable.keys), [ksm])
        XCTAssertTrue(page.localOnly.isEmpty)
        XCTAssertEqual(Set(indexer.requests.map(\.chain)), ["SORA 2", "Polkadot", "Kusama", "Polkadot Asset Hub", "Kusama Asset Hub", "Westend"])
        XCTAssertEqual(page.items.map(\.id), [ethSend.id], "transfers sent from this Mac are still listed")

        let polkadotOnly = try await network.activity(of: both, assets: [.native(dot)], before: nil, limit: 10)
        XCTAssertTrue(polkadotOnly.localOnly.isEmpty)
        XCTAssertTrue(polkadotOnly.unavailable.isEmpty)
    }
}
