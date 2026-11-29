import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

enum SoraHistoryFixture {
    static let emptyPi: [String: Any] = ["data": [
        "indexerCapabilities": ["genesisHash": "0x" + ChainID.soraMainnet.rawValue, "indexedBlock": 30_000_000, "historyReady": true],
        "historyElements": ["edges": [], "nodes": [], "pageInfo": ["hasNextPage": false]]
    ]]
}

final class SoraHistoryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let account = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ"
    private let peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
    private let xor = AssetID.native(.soraMainnet)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func watch(live: Bool = false) async throws -> (EngineStore, NetworkServices, WalletID) {
        let configuration = URLSessionConfiguration.ephemeral
        if !live { configuration.protocolClasses = [EngineStubURLProtocol.self] }
        let session = URLSession(configuration: configuration)
        let store = EngineStore(configuration: .init(storageDirectory: root, keychainService: root.lastPathComponent, urlSession: session))
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: account, evmAddress: nil))
        return (store, NetworkServices(store: store, session: session), wallet.id)
    }

    func testBatchedIncomingAndExternalSendsContinueWithinABlockAndMatchLocalActivity() async throws {
        let (store, service, wallet) = try await watch()
        let outgoing = "0x" + String(repeating: "a", count: 64)
        let batch = "0x" + String(repeating: "b", count: 64)
        let legacy = "0x" + String(repeating: "d", count: 64)
        let time = "29/11/2026 19:38:12", summer = "27/04/2021 22:15:24"
        func listing(_ hash: String, _ id: String, from: String, to: String, block: Int, date: String) -> [String: Any] {
            ["hash": hash, "block": block, "extrinsic_id": id, "assetId": NetworkServices.soraXorAssetID,
             "time": date, "from": from, "to": to, "amount": "0.0000"]
        }
        let sent = listing(outgoing, "10-1", from: account, to: peer, block: 10, date: time)
        let received = listing(batch, "10-2", from: peer, to: account, block: 10, date: time)
        let old = listing(legacy, legacy, from: peer, to: account, block: 5, date: summer)
        let indexed = [received, received, sent, old]
        EngineStubURLProtocol.install { [self] request in
            let url = try XCTUnwrap(request.url)
            if url.host == "pi.soramitsu.io" { return SoraHistoryFixture.emptyPi }
            let params = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)).queryItems ?? []
            let query = Dictionary(uniqueKeysWithValues: params.map { ($0.name, $0.value ?? "") })
            if url.path == "/history/transfers/" + account {
                XCTAssertEqual(query["symbol"], "XOR")
                let start: Int
                switch query["before"] {
                case nil, "11-0-0": start = 0
                case "6-0-0": start = 3
                case let token?: start = try XCTUnwrap(Int(token.dropFirst("position".count)))
                }
                let end = min(start + (Int(query["limit"] ?? "") ?? 0), indexed.count)
                var page: [String: Any] = ["data": Array(indexed[start..<end])]
                if end < indexed.count { page["next_before"] = "position\(end)" }
                return page
            }
            if url.path == "/search" {
                XCTAssertEqual(query["q"], legacy)
                let args = ["from": peer, "to": account, "amount": "0.000000000000000007", "assetId": NetworkServices.soraXorAssetID]
                let detail: [String: Any] = ["block": 5, "hash": legacy, "section": "assets", "method": "transfer", "success": 1,
                                             "args_json": String(decoding: try JSONEncoder().encode(args), as: UTF8.self)]
                return ["type": "extrinsic", "data": detail] as [String: Any]
            }
            let isBatch = url.path == "/history/extrinsic/10/2"
            XCTAssertTrue(isBatch || url.path == "/history/extrinsic/10/1")
            let move: [String: Any] = ["s": "balances", "m": "Transfer", "d": [
                "from": isBatch ? peer : account, "to": isBatch ? account : peer, "amount": isBatch ? "9" : "1,234"
            ]]
            let events = try JSONSerialization.data(withJSONObject: isBatch ? [move, move] : [move])
            return ["hash": isBatch ? batch : outgoing, "block": 10, "section": isBatch ? "utility" : "assets",
                    "method": isBatch ? "batch" : "transfer", "success": 1, "events_json": String(decoding: events, as: UTF8.self)] as [String: Any]
        }
        var cursor: ActivityCursor?
        var rows: [ActivityItem] = []
        repeat {
            let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            XCTAssertTrue(page.localOnly.isEmpty)
            rows += page.items
            cursor = page.nextCursor
        } while cursor != nil && rows.count <= 4
        XCTAssertNil(cursor)
        XCTAssertEqual(rows.map(\.direction), [.incoming, .incoming, .outgoing, .incoming])
        XCTAssertEqual(rows.map(\.amount.units), ["9", "9", "1234", "7"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
        XCTAssertEqual(rows.last?.timestamp, ISO8601DateFormatter().date(from: "2021-04-27T20:15:24Z"))
        var local = try XCTUnwrap(rows.first { $0.hash == outgoing })
        local = ActivityItem(id: "local-send", walletID: wallet, assetID: xor, direction: local.direction,
                             counterparty: peer, amount: local.amount, fee: nil, timestamp: local.timestamp,
                             status: .success, hash: outgoing, explorerURL: nil)
        try await store.record(local)
        let refreshed = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertTrue(refreshed.unavailable.isEmpty)
        XCTAssertEqual(refreshed.items.filter { $0.hash == outgoing }.map(\.id), [local.id])
        XCTAssertEqual(refreshed.items.count, 4)
        EngineStubURLProtocol.install { _ in EngineStubURLProtocol.Response(status: 503, body: [:] as [String: String]) }
        let offline = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertNotNil(offline.unavailable[.soraMainnet])
        XCTAssertTrue(offline.localOnly.isEmpty)
        XCTAssertEqual(offline.items, [local])
    }

    func testPiOnlySendAndSharedSendMergeWithIncomingPiLookupAcrossPages() async throws {
        let (_, service, wallet) = try await watch()
        let failed = "0x" + String(repeating: "f", count: 64)
        let sent = "0x" + String(repeating: "e", count: 64)
        let receipt = "0x" + String(repeating: "d", count: 64)
        let ids = [failed, sent, receipt]
        func piNode(_ id: String) -> [String: Any] {
            let index = ids.firstIndex(of: id)!
            let sender = id == receipt ? peer : account
            return ["id": id, "type": "CALL", "module": "assets", "method": "transfer", "blockHeight": 100 - index,
                    "timestamp": 1795977492 - index * 6, "execution": ["success": id != failed], "address": sender,
                    "networkFee": "13", "data": ["from": sender, "to": id == receipt ? account : peer,
                                                "assetId": NetworkServices.soraXorAssetID, "amount": "0.000000000000000111"]]
        }
        func respond(_ request: URLRequest, offlineArchive: Bool) throws -> Any {
            let url = try XCTUnwrap(request.url)
            if url.host == "pi.soramitsu.io" {
                let body = try EngineStubURLProtocol.body(request)
                let vars = try XCTUnwrap(body["variables"] as? [String: Any])
                let content: [String: Any]
                if (body["query"] as? String)?.contains("WalletXorAccount") == true {
                    let start = (vars["after"] as? String).flatMap(Int.init) ?? 0
                    let count = min(2, start + (vars["first"] as? Int ?? 0))
                    let edges: [[String: Any]] = (start..<count).map { ["cursor": String($0 + 1), "node": piNode(ids[$0])] }
                    content = ["edges": edges, "pageInfo": ["hasNextPage": count < 2]]
                } else {
                    let filter = try XCTUnwrap(vars["filter"] as? [String: [String: [String]]])
                    content = ["nodes": (filter["id"]?["in"] ?? []).map(piNode)]
                }
                return ["data": ["historyElements": content, "indexerCapabilities": [
                    "genesisHash": "0x" + ChainID.soraMainnet.rawValue, "historyReady": true, "indexedBlock": 101
                ]]]
            }
            if offlineArchive { return EngineStubURLProtocol.Response(status: 503, body: [:] as [String: String]) }
            XCTAssertEqual(url.path, "/history/transfers/" + account, "Pi supplies the exact amounts; no explorer detail requests are needed.")
            let data: [[String: Any]] = [sent, receipt].enumerated().map { index, hash in
                ["block": 99 - index, "hash": hash, "extrinsic_id": "\(99 - index)-1", "assetId": NetworkServices.soraXorAssetID,
                 "time": "29/11/2026 19:38:06", "amount": "0.0000", "from": index == 0 ? account : peer, "to": index == 0 ? peer : account]
            }
            return ["data": data]
        }
        EngineStubURLProtocol.install { try respond($0, offlineArchive: false) }
        var cursor: ActivityCursor?, items: [ActivityItem] = []
        repeat {
            let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            items += page.items
            cursor = page.nextCursor
        } while cursor != nil && items.count <= 3
        XCTAssertNil(cursor)
        XCTAssertEqual(items.map(\.hash), ids)
        XCTAssertEqual(items.map(\.status), [.failed, .success, .success])
        XCTAssertEqual(items.map(\.amount.units), ["111", "111", "111"])
        XCTAssertEqual(items.map(\.direction), [.outgoing, .outgoing, .incoming])
        XCTAssertEqual(items.map { $0.fee?.units }, ["13", "13", nil])
        EngineStubURLProtocol.install { try respond($0, offlineArchive: true) }
        let justPi = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertNotNil(justPi.unavailable[.soraMainnet])
        XCTAssertEqual(justPi.items.map(\.hash), [failed, sent])
    }

    func testLiveWatchOnlyAccountShowsIncomingAndExternalSendWithExactAmounts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let (_, service, wallet) = try await watch(live: true)
        let latest = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 1)
        XCTAssertTrue(latest.unavailable.isEmpty, "\(latest.unavailable)")
        XCTAssertFalse(latest.items.isEmpty)
        // Anchor this pair of historical transfers so future activity of the public account cannot displace the fixture.
        let boundary = HistoryBoundary(timestamp: 1_796_000_000, id: "", block: 28_552_227)
        let start = try HistoryPosition(wallet: wallet, filter: [xor], networks: [.init(chain: .soraMainnet, after: boundary)]).cursor()
        let sent = try await service.activity(of: wallet, assets: [xor], before: start, limit: 1)
        XCTAssertTrue(sent.unavailable.isEmpty, "\(sent.unavailable)")
        let next = try XCTUnwrap(sent.nextCursor)
        let received = try await service.activity(of: wallet, assets: [xor], before: next, limit: 1)
        XCTAssertTrue(received.unavailable.isEmpty, "\(received.unavailable)")
        let rows = sent.items + received.items
        XCTAssertEqual(rows.map(\.hash), [
            "0x6dde2d4bb09cf297a550cb9a14ab4fef3da78b1085c4a5bc70959a24c1606c15",
            "0x1357fb314d2b2b32a4879d0c38dad246259d5711ec045eda007464627a5dea8c"
        ])
        XCTAssertEqual(rows.map(\.direction), [.outgoing, .incoming])
        XCTAssertEqual(rows.map(\.amount.plainString), ["1", "3"])
        XCTAssertEqual(rows.map(\.counterparty), [peer, peer])
        XCTAssertEqual(rows.first?.fee?.units, "100018412589707326")
        XCTAssertEqual(rows.first?.timestamp, ISO8601DateFormatter().date(from: "2026-11-29T18:38:12Z"))
        XCTAssertNil(rows.last?.fee)
        print("Mainnet XOR Activity: \(rows.map { "\($0.direction) \($0.amount) XOR \($0.hash ?? "")" })")
    }
}
