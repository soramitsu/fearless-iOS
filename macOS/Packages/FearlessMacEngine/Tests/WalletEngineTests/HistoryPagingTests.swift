import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// A Subsquid history indexer over fixed rows. It answers the engine's query
/// the way the relay indexers do: rows of the account ordered by timestamp,
/// then id, both descending, after the keyset boundary, up to the limit.
private final class FakeIndexer: @unchecked Sendable {
    struct Row {
        let id: String
        let timestamp: Int64
        var from = "elsewhere"
        var to = "elsewhere"
        var amount = "100"
        var fee: String?
        var hash: String?
        var success = true
    }

    struct Request {
        let chain: String
        let query: String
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
        let chain = try XCTUnwrap(request.url.flatMap { names[$0.absoluteString] }, "unexpected host \(String(describing: request.url))")
        let body = try EngineStubURLProtocol.body(request)
        let query = try XCTUnwrap(body["query"] as? String)
        let variables = try XCTUnwrap(body["variables"] as? [String: Any])
        return try lock.withLock { () throws -> Any in
            log.append(Request(chain: chain, query: query, variables: variables))
            // Hash lookups (reconciliation of old records) fail, so only paging can resolve a record here.
            if failing.contains(chain) || variables["hash"] != nil {
                return EngineStubURLProtocol.Response(status: 503, body: ["errors": [["message": "unavailable"]]])
            }
            XCTAssertTrue(query.contains("orderBy:[timestamp_DESC, id_DESC]"))
            let limit = try XCTUnwrap(variables["limit"] as? Int)
            var result = (rows[chain] ?? []).sorted { ($0.timestamp, $0.id) > ($1.timestamp, $1.id) }
            if let before = variables["before"] as? Int64 ?? (variables["before"] as? Int).map(Int64.init) {
                let beforeID = try XCTUnwrap(variables["beforeID"] as? String)
                XCTAssertTrue(query.contains("{OR:[{timestamp_lt:$before}, {timestamp_eq:$before, id_lt:$beforeID}]}"))
                result = result.filter { $0.timestamp < before || ($0.timestamp == before && $0.id < beforeID) }
            }
            let elements: [[String: Any]] = result.prefix(limit).map { row in
                var transfer: [String: Any] = ["from": row.from, "to": row.to, "amount": row.amount]
                transfer["fee"] = row.fee
                var element: [String: Any] = ["id": row.id, "timestamp": row.timestamp, "success": row.success, "transfer": transfer]
                element["extrinsicHash"] = row.hash
                return element
            }
            return ["data": ["historyElements": elements]]
        }
    }
}

final class HistoryPagingTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: EngineStore!
    var network: NetworkServices!
    private let indexer = FakeIndexer()
    var wallet: WalletID!
    var dot: ChainID!
    var ksm: ChainID!
    var dotAddress = ""
    var ksmAddress = ""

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

    private func incoming(_ id: String, _ timestamp: Int64, on chain: String = "Polkadot") -> FakeIndexer.Row {
        FakeIndexer.Row(id: id, timestamp: timestamp, to: chain == "Polkadot" ? dotAddress : ksmAddress)
    }

    /// Reads every page; returns them in order.
    private func allPages(_ assets: [AssetID], limit: Int, maximum: Int = 20) async throws -> [ActivityPage] {
        var pages: [ActivityPage] = []
        var cursor: ActivityCursor?
        repeat {
            let page = try await network.activity(of: wallet, assets: assets, before: cursor, limit: limit)
            pages.append(page)
            cursor = page.nextCursor
        } while cursor != nil && pages.count < maximum
        XCTAssertNil(cursor, "history never ended")
        return pages
    }

    private func ids(_ page: ActivityPage) -> [String] {
        page.items.map { String($0.id.split(separator: "/").last ?? "") }
    }

    func testPagesContinueAcrossEqualTimestampsWithoutGapsOrDuplicates() async throws {
        // Four rows share one timestamp; page boundaries fall inside that group twice.
        indexer.set("Polkadot", [
            incoming("e", 300), incoming("d", 200), incoming("c", 200), incoming("b", 200),
            incoming("a", 200), incoming("z", 100), incoming("y", 50)
        ])
        let pages = try await allPages([.native(dot)], limit: 2)
        XCTAssertEqual(pages.map(ids), [["e", "d"], ["c", "b"], ["a", "z"], ["y"]])
        XCTAssertTrue(pages.allSatisfy(\.unavailable.isEmpty))
        let requests = indexer.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests.map { $0.variables["limit"] as? Int }, [3, 3, 3, 3], "one row more than the page")
        XCTAssertNil(requests[0].variables["before"])
        XCTAssertEqual(requests[1].variables["before"] as? Int, 200)
        XCTAssertEqual(requests[1].variables["beforeID"] as? String, "d")
        XCTAssertEqual(requests[2].variables["beforeID"] as? String, "b")
        XCTAssertEqual(requests[3].variables["before"] as? Int, 100)
        XCTAssertEqual(requests[3].variables["beforeID"] as? String, "z")
    }

    func testAFullLastPageEndsTheHistoryWithoutAnEmptyRequest() async throws {
        indexer.set("Polkadot", [incoming("d", 40), incoming("c", 30), incoming("b", 20), incoming("a", 10)])
        let pages = try await allPages([.native(dot)], limit: 2)
        XCTAssertEqual(pages.map(ids), [["d", "c"], ["b", "a"]])
        XCTAssertNotNil(pages[0].nextCursor)
        XCTAssertNil(pages[1].nextCursor)
        XCTAssertEqual(indexer.requests.count, 2)

        indexer.set("Polkadot", [])
        let empty = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 2)
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNil(empty.nextCursor)
    }

    func testMergedPagesWaitForOlderRowsOfANetworkWithMore() async throws {
        indexer.set("Polkadot", [incoming("p100", 100), incoming("p90", 90), incoming("p80", 80), incoming("p70", 70), incoming("p60", 60)])
        indexer.set("Kusama", [incoming("k85", 85, on: "Kusama"), incoming("k50", 50, on: "Kusama")])
        let pages = try await allPages([.native(dot), .native(ksm)], limit: 3)
        // Kusama's row at 50 must not come before Polkadot's rows at 80…60, still on Polkadot's next page.
        XCTAssertEqual(pages.map(ids), [["p100", "p90", "k85"], ["p80", "p70", "p60"], ["k50"]])
        let all = pages.flatMap(\.items)
        XCTAssertEqual(all.map(\.timestamp), all.map(\.timestamp).sorted(by: >))
        XCTAssertEqual(Set(all.map(\.id)).count, 7)
        XCTAssertEqual(all.first { $0.id.hasSuffix("/k85") }?.assetID, .native(ksm))
    }

    func testMergeCutHoldsBackRowsOlderThanTheOldestRowOfANetworkWithMore() {
        func batch(_ stamps: [Int64], more: Bool) -> HistoryBatch {
            HistoryBatch(rows: stamps.map { HistoryRow(key: HistoryBoundary(timestamp: $0, id: "\($0)"), item: nil) }, hasMore: more)
        }
        let dot: ChainID = "dot", ksm: ChainID = "ksm", wnd: ChainID = "wnd"
        let merged = NetworkServices.mergeHistory(
            [(dot, batch([100, 90], more: true)), (ksm, batch([95, 90, 40], more: false)), (wnd, batch([], more: false))],
            limit: 10
        )
        XCTAssertEqual(merged.rows.map(\.key.timestamp), [100, 95, 90, 90], "equal timestamps keep catalog order")
        XCTAssertEqual(merged.taken, [dot: 2, ksm: 2, wnd: 0])
        let trimmed = NetworkServices.mergeHistory([(dot, batch([100, 90], more: false)), (ksm, batch([95], more: false))], limit: 2)
        XCTAssertEqual(trimmed.rows.map(\.key.timestamp), [100, 95])
        XCTAssertEqual(trimmed.taken, [dot: 1, ksm: 1])
    }

    func testAFailingNetworkIsReportedWhileTheOthersPage() async throws {
        indexer.set("Polkadot", [incoming("p100", 100), incoming("p90", 90), incoming("p80", 80), incoming("p70", 70)])
        indexer.set("Kusama", [incoming("k95", 95, on: "Kusama"), incoming("k85", 85, on: "Kusama"), incoming("k60", 60, on: "Kusama")])
        let assets: [AssetID] = [.native(dot), .native(ksm)]

        // First page: Kusama fails, is reported, and Refresh (not the cursor) retries it.
        indexer.setFailing("Kusama", true)
        let first = try await network.activity(of: wallet, assets: assets, before: nil, limit: 2)
        XCTAssertEqual(ids(first), ["p100", "p90"])
        XCTAssertNotNil(first.unavailable[ksm])
        XCTAssertNil(first.unavailable[dot])
        indexer.clearRequests()
        indexer.setFailing("Kusama", false)
        let second = try await network.activity(of: wallet, assets: assets, before: first.nextCursor, limit: 2)
        XCTAssertEqual(ids(second), ["p80", "p70"])
        XCTAssertEqual(indexer.requests.map(\.chain), ["Polkadot"])
        XCTAssertNil(second.nextCursor)

        // Later page: Kusama fails, Polkadot keeps paging, and the next page retries Kusama where it stopped.
        let page1 = try await network.activity(of: wallet, assets: assets, before: nil, limit: 2)
        XCTAssertEqual(ids(page1), ["p100", "k95"])
        indexer.setFailing("Kusama", true)
        let page2 = try await network.activity(of: wallet, assets: assets, before: page1.nextCursor, limit: 2)
        XCTAssertEqual(ids(page2), ["p90", "p80"])
        XCTAssertEqual(page2.unavailable[ksm], "Network problem: The history indexer is unavailable.")
        XCTAssertNotNil(page2.nextCursor)
        indexer.setFailing("Kusama", false)
        indexer.clearRequests()
        let page3 = try await network.activity(of: wallet, assets: assets, before: page2.nextCursor, limit: 2)
        XCTAssertEqual(ids(page3), ["k85", "p70"])
        let retried = try XCTUnwrap(indexer.requests.first { $0.chain == "Kusama" })
        XCTAssertEqual(retried.variables["beforeID"] as? String, "k95")
        XCTAssertTrue(page3.unavailable.isEmpty)
        let page4 = try await network.activity(of: wallet, assets: assets, before: page3.nextCursor, limit: 2)
        XCTAssertEqual(ids(page4), ["k60"])
        XCTAssertNil(page4.nextCursor)
        let shown = [page1, page2, page3, page4].flatMap(ids)
        XCTAssertEqual(shown.sorted(), ["k60", "k85", "k95", "p100", "p70", "p80", "p90"])
    }

    func testPendingLocalTransferIsResolvedByARowOnALaterPage() async throws {
        let local = try ActivityItem(
            id: "local-transfer",
            walletID: wallet,
            assetID: .native(dot),
            direction: .outgoing,
            counterparty: "14ScPaB87Aj2upYK8wHjyEbqosuvur2NbSy7x7F1s3VmCfdL",
            amount: XCTUnwrap(TokenAmount(units: "100", decimals: 10)),
            fee: nil,
            timestamp: Date(timeIntervalSince1970: 1_000),
            status: .pending,
            hash: "0xbeef",
            explorerURL: nil
        )
        try await store.record(local)
        indexer.set("Polkadot", [
            incoming("p300", 300), incoming("p200", 200),
            FakeIndexer.Row(id: "p100", timestamp: 100, from: dotAddress, to: "14ScPaB87Aj2upYK8wHjyEbqosuvur2NbSy7x7F1s3VmCfdL",
                            fee: "7", hash: "0xBEEF")
        ])
        let first = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 2)
        XCTAssertEqual(first.items.map(\.id), ["local-transfer", dot.rawValue + "/p300", dot.rawValue + "/p200"])
        XCTAssertEqual(first.items.first?.status, .pending)
        let second = try await network.activity(of: wallet, assets: [.native(dot)], before: first.nextCursor, limit: 2)
        XCTAssertEqual(second.items.map(\.id), ["local-transfer"], "the row replaces the earlier copy instead of a second entry")
        XCTAssertEqual(second.items.first?.status, .success)
        XCTAssertEqual(second.items.first?.fee?.units, "7")
        XCTAssertNil(second.nextCursor)
        let stored = try await store.localActivity(wallet)
        XCTAssertEqual(stored.map(\.status), [.success])
        // Once resolved, every page carries the record (the table keeps one copy per id),
        // and the row never appears as its own entry.
        let again = try await allPages([.native(dot)], limit: 2).flatMap(\.items)
        XCTAssertEqual(Set(again.filter { $0.hash?.lowercased() == "0xbeef" }.map(\.id)), ["local-transfer"])
        XCTAssertEqual(Set(again.map(\.id)).count, 3)
    }

    func testCursorBelongsToItsWalletAndFilter() async throws {
        indexer.set("Polkadot", [incoming("b", 20), incoming("a", 10)])
        let first = try await network.activity(of: wallet, assets: [.native(dot)], before: nil, limit: 1)
        let cursor = try XCTUnwrap(first.nextCursor)
        let other = try await store.addWallet(name: "Other", source: .watchOnly(
            substrateAddress: "14ScPaB87Aj2upYK8wHjyEbqosuvur2NbSy7x7F1s3VmCfdL", evmAddress: nil
        )).id
        for (id, assets) in [(other, [AssetID.native(dot)]), (wallet, nil), (wallet, [.native(dot), .native(ksm)])] as [(WalletID, [AssetID]?)] {
            do {
                _ = try await network.activity(of: id, assets: assets, before: cursor, limit: 1)
                XCTFail("A cursor of another view was accepted")
            } catch { XCTAssertTrue(error is WalletError) }
        }
        do {
            _ = try await network.activity(of: wallet, assets: [.native(dot)], before: ActivityCursor(state: Data("{}".utf8)), limit: 1)
            XCTFail("A malformed cursor was accepted")
        } catch { XCTAssertTrue(error is WalletError) }
        let next = try await network.activity(of: wallet, assets: [.native(dot)], before: cursor, limit: 1)
        XCTAssertEqual(ids(next), ["a"])
    }
}
