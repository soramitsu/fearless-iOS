import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraArchiveTests: XCTestCase {
    private let modernHash = "0x" + String(repeating: "a", count: 64)
    private let archivedHash = "0x" + String(repeating: "b", count: 64)
    private let paymentHash = "0x" + String(repeating: "c", count: 64)
    private let address = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ"
    private let peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
    private let xor = "0x02" + String(repeating: "00", count: 31)
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func network() -> (EngineStore, NetworkServices) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        return (store, NetworkServices(store: store, session: session))
    }

    private func listing(block: Int, id: String, hash: String, from: String, to: String) -> [String: Any] {
        ["time": block == 10 ? "04/04/2026 19:07:06" : "23/03/2026 22:05:18", "block": block, "extrinsic_id": id, "hash": hash, "from": from, "to": to, "amount": "0.0000", "assetId": xor]
    }

    private func detail(block: Int, hash: String, args: [String: Any], events: [[String: Any]] = []) throws -> [String: Any] {
        func json(_ object: Any) throws -> String {
            try String(decoding: JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }
        return try ["block": block, "hash": hash, "time": block == 10 ? "04/04/2026 19:07:06" : "23/03/2026 22:05:18",
                    "extrinsic_id": "\(block)-1", "extrinsic_index": "1", "section": "assets", "method": "transfer", "signer": address, "success": 1,
                    "args_json": json(args), "events_json": json(events)]
    }

    func testActivityPagesThroughSplitBatchAndArchivedTransferAtFullPrecision() async throws {
        let (store, network) = network()
        let wallet = try await store.addWallet(name: "Public", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        let modern = listing(block: 10, id: "10-1", hash: modernHash, from: address, to: peer)
        let archived = listing(block: 9, id: archivedHash, hash: archivedHash, from: peer, to: address)
        let transfer: [String: Any] = ["from": address, "to": peer, "amount": "409,660,926,289,176,532"]
        let events: [[String: Any]] = [
            ["s": "balances", "m": "Transfer", "d": transfer],
            ["s": "assets", "m": "Transfer", "d": [address, peer, ["code": xor], "409,660,926,289,176,532"] as [Any]],
            ["s": "balances", "m": "Transfer", "d": ["from": address, "to": peer, "amount": "1"]],
            ["s": "transactionPayment", "m": "TransactionFeePaid", "d": ["who": address, "actualFee": "123"]]
        ]
        let detail = try detail(block: 10, hash: modernHash, args: [:], events: events)
        let old = try self.detail(block: 9, hash: archivedHash, args: [
            "assetId": xor, "from": peer, "to": address, "amount": "123456789.000000000000000001"
        ])
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "pi.soramitsu.io" { throw URLError(.cannotConnectToHost) }
            if url.path.hasPrefix("/history/extrinsics/") { return SoraHistoryFixture.emptySigner }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            switch url.path {
            case "/history/transfers/" + self.address:
                XCTAssertTrue(query.contains(URLQueryItem(name: "symbol", value: "XOR")))
                switch query.first(where: { $0.name == "before" })?.value {
                case nil, "11-0-0": return ["data": [modern], "next_before": "10-3-1"] as [String: Any]
                case "10-3-1": return ["data": [modern, archived]] as [String: Any]
                default: throw URLError(.badURL)
                }
            case "/history/extrinsic/9/1": return old
            case "/history/extrinsic/10/1": return detail
            case "/search":
                XCTAssertEqual(query.first?.value, self.archivedHash)
                return ["type": "extrinsic", "data": old] as [String: Any]
            default: throw URLError(.badURL)
            }
        }
        let asset = AssetID.native(.soraMainnet)
        let first = try await network.activity(of: wallet.id, assets: [asset], before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        XCTAssertEqual(first.items.map(\.amount.units), ["1"])
        let next = try await network.activity(of: wallet.id, assets: [asset], before: XCTUnwrap(first.nextCursor), limit: 10)
        XCTAssertTrue(next.unavailable.isEmpty)
        XCTAssertNil(next.nextCursor)
        XCTAssertEqual(next.items.map(\.direction), [.outgoing, .incoming])
        XCTAssertEqual(next.items.map(\.amount.units), ["409660926289176532", "123456789000000000000000001"])
        XCTAssertEqual(next.items.first?.fee?.units, "123")
        XCTAssertEqual(next.items.first?.explorerURL?.absoluteString, "https://sorametrics.org/sorav2?tab=extrinsics&q=\(modernHash)")
        XCTAssertEqual(next.items.last?.timestamp.timeIntervalSince1970, 1_774_299_918)
        XCTAssertEqual(Set((first.items + next.items).map(\.id)).count, 3)
        let chain = try Catalog.chain(.soraMainnet)
        let byHash = try await network.history(chain, wallet: wallet.id, address: address, hash: archivedHash)
        XCTAssertEqual(byHash, [next.items[1]])
    }

    func testArchivedBatchSearchResolvesTransferEventsFromItsBlockAndExtrinsicIndex() async throws {
        let (store, network) = network()
        let wallet = try await store.addWallet(name: "Public", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        let listed = listing(block: 10, id: archivedHash, hash: archivedHash, from: peer, to: address)
        var detail = try detail(block: 10, hash: archivedHash, args: [:], events: [
            ["s": "balances", "m": "Transfer", "d": ["from": peer, "to": address, "amount": "7"]]
        ])
        detail["section"] = "utility"
        detail["method"] = "batchAll"
        var hit = detail
        hit["events_json"] = NSNull()
        EngineStubURLProtocol.install { request in
            if request.url?.host == "pi.soramitsu.io" { throw URLError(.cannotConnectToHost) }
            if request.url?.path.hasPrefix("/history/extrinsics/") == true { return SoraHistoryFixture.emptySigner }
            switch request.url?.path {
            case "/history/transfers/" + self.address: return ["data": [listed]]
            case "/search": return ["type": "extrinsic", "data": hit] as [String: Any]
            case "/history/extrinsic/10/1": return detail
            default: throw URLError(.unsupportedURL)
            }
        }
        let page = try await network.activity(of: wallet.id, assets: [.native(.soraMainnet)], before: nil, limit: 2)
        XCTAssertTrue(page.unavailable.isEmpty)
        XCTAssertEqual(page.items.map(\.amount.units), ["7"])
        XCTAssertEqual(page.items.map(\.direction), [.incoming])
    }

    func testRateLimitedListRetriesAndResolvesDirectTransferByHashWhenDetailIsBusy() async throws {
        let (store, network) = network()
        let wallet = try await store.addWallet(name: "Public", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        let transfer = listing(block: 10, id: "10-1", hash: paymentHash, from: address, to: peer)
        let call = try detail(block: 10, hash: paymentHash, args: [
            "assetId": ["code": xor], "to": peer, "amount": "1,000,000,000,000,000,001"
        ])
        var listRequests = 0
        EngineStubURLProtocol.install { request in
            if request.url?.host == "pi.soramitsu.io" { throw URLError(.cannotConnectToHost) }
            if request.url?.path.hasPrefix("/history/extrinsics/") == true { return SoraHistoryFixture.emptySigner }
            switch request.url?.path {
            case "/history/transfers/" + self.address:
                listRequests += 1
                if listRequests == 1 { return EngineStubURLProtocol.Response(status: 429, body: [:], headers: ["Retry-After": "0"]) }
                return ["data": [transfer]]
            case "/history/extrinsic/10/1": return EngineStubURLProtocol.Response(status: 429, body: [:])
            case "/search": return ["type": "extrinsic", "data": call] as [String: Any]
            default: throw URLError(.cannotConnectToHost)
            }
        }
        let page = try await network.activity(of: wallet.id, assets: [.native(.soraMainnet)], before: nil, limit: 2)
        XCTAssertTrue(page.unavailable.isEmpty)
        XCTAssertEqual(listRequests, 2)
        XCTAssertEqual(page.items.map(\.amount.units), ["1000000000000000001"])
        XCTAssertEqual(page.items.map(\.direction), [.outgoing])
    }

    func testLiveSoraActivityPagesAndPreservesAmountsSmallerThanTheExplorerDisplayPrecision() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        var configuration = WalletEngineConfiguration.default
        configuration.storageDirectory = directory
        configuration.keychainService = directory.lastPathComponent
        let live = WalletEngineFactory.makeLiveServices(configuration: configuration)
        let wallet = try await live.wallets.addWallet(name: "Public", source: .watchOnly(substrateAddress: peer, evmAddress: nil))
        let hash = "0x9cca972282da7c9b20f0eadcf6562b6d508bfd1800a629e34f719af013b6fef5"
        let archive = "0x59d41b0ec179a8a971246f6002dd746fe75d405632f6002958a0236717693611"
        var items: [ActivityItem] = []
        // The two transfers are more than 20 rows apart. Page from the block
        // immediately after each one so later activity cannot move them out of scope.
        let anchors = [
            HistoryBoundary(timestamp: 1_775_322_427, id: "", block: 25_558_208),
            HistoryBoundary(timestamp: 1_764_727_135, id: "", block: 23_798_406)
        ]
        for boundary in anchors {
            var cursor: ActivityCursor? = try HistoryPosition(
                wallet: wallet.id, filter: [.native(.soraMainnet)], networks: [.init(chain: .soraMainnet, after: boundary)]
            ).cursor()
            for _ in 0 ..< 2 {
                let page = try await live.activity.activity(of: wallet.id, assets: [.native(.soraMainnet)], before: cursor, limit: 2)
                XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
                XCTAssertTrue(page.localOnly.isEmpty)
                XCTAssertFalse(page.items.isEmpty)
                XCTAssertTrue(Set(items.map(\.id)).isDisjoint(with: page.items.map(\.id)))
                items += page.items
                guard let next = page.nextCursor else { break }
                cursor = next
            }
        }
        XCTAssertGreaterThan(items.count, 4, "At least one historical window must return a second page")
        let precise = try XCTUnwrap(items.first { $0.hash == hash })
        XCTAssertEqual(precise.direction, .incoming)
        XCTAssertEqual(precise.amount.units, "409660926289176532")
        let old = try XCTUnwrap(items.first { $0.hash == archive })
        XCTAssertEqual(old.direction, .outgoing)
        XCTAssertEqual(old.amount.units, "350000000000000000000000000")
        print("SORA 2 paginated \(items.count) indexed transfers, including \(precise.amount.plainString) XOR and the archived 350000000 XOR transfer.")
    }

    func testRejectsInconsistentDetailsAndIgnoresOtherAssetsAndAccounts() async throws {
        let (store, network) = network()
        let wallet = try await store.addWallet(name: "Public", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        var other = listing(block: 9, id: "9-1", hash: "other", from: address, to: peer)
        other["assetId"] = "not-xor"
        let foreign = listing(block: 9, id: "9-1", hash: "foreign", from: "foreign", to: peer)
        let valid = listing(block: 10, id: "10-1", hash: paymentHash, from: address, to: peer)
        let wrong = try detail(block: 10, hash: "fork", args: [:])
        EngineStubURLProtocol.install { request in
            if request.url?.path.hasPrefix("/history/transfers/") == true { return ["data": [other, foreign, valid]] }
            if request.url?.host == "pi.soramitsu.io" || request.url?.path.hasPrefix("/history/extrinsics/") == true {
                throw URLError(.cannotConnectToHost)
            }
            XCTAssertEqual(request.url?.path, "/history/extrinsic/10/1")
            return wrong
        }
        let page = try await network.activity(of: wallet.id, assets: [.native(.soraMainnet)], before: nil, limit: 5)
        XCTAssertNotNil(page.unavailable[.soraMainnet])
        XCTAssertTrue(page.localOnly.isEmpty)
        XCTAssertTrue(page.items.isEmpty)
    }
}
