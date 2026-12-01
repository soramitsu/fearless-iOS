import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraMergeRecoveryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let address = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ"
    private let peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
    private let xor = AssetID.native(.soraMainnet)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func watch(live: Bool = false) async throws -> (NetworkServices, WalletID) {
        let config = URLSessionConfiguration.ephemeral
        if !live { config.protocolClasses = [EngineStubURLProtocol.self] }
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        return (NetworkServices(store: store, session: session), wallet.id)
    }

    private func tx(_ index: Int) -> String { "0x" + String(repeating: String(index), count: 64) }

    // All three transfers share one block. Pi discovers the two sends in order
    // 3, 2. The archive lists receipt 1 and the same sends in event order 2, 3.
    private func install(pi: Bool = true, archive: Bool = true, explorerSigner: Bool = false, hosts: Locked<[String]>? = nil) {
        EngineStubURLProtocol.install { [self] request in
            let url = try XCTUnwrap(request.url)
            hosts?.mutate { $0.append(url.host ?? "") }
            let unavailable = EngineStubURLProtocol.Response(status: 503, body: ["error": "temporarily unavailable"])
            if url.host == "pi.soramitsu.io" {
                guard pi else { return unavailable }
                XCTAssertEqual(url.path, "/xor-history/v1/accounts/" + address)
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let after = query.first { $0.name == "after" }?.value.flatMap(Int.init) ?? 4
                let limit = Int(query.first { $0.name == "first" }?.value ?? "") ?? 0
                let hash = query.first { $0.name == "hash" }?.value
                let ids = [3, 2, 1].filter { $0 < after && (hash == nil || hash == tx($0)) }
                let edges: [[String: Any]] = ids.prefix(limit).map { index in
                    ["cursor": String(index), "node": ["hash": tx(index), "ordinal": 0, "block": 100, "timestamp": 1795977492,
                     "from": index == 1 ? peer : address, "to": index == 1 ? address : peer, "amount": String(index),
                     "success": true, "fee": index == 1 ? NSNull() as Any : "100"]]
                }
                return SoraHistoryFixture.piPage(edges, more: ids.count > limit)
            }
            guard archive else { return unavailable }
            if url.path == "/history/extrinsics/" + address {
                guard explorerSigner else { return unavailable }
                let signed: [[String: Any]] = try [4, 3, 2].map { index in
                    let args = ["assetId": NetworkServices.soraXorAssetID, "from": address, "to": peer,
                                "amount": "\(index).000000000000000000"]
                    return ["time": "29/11/2026 19:38:12", "block": 100, "extrinsic_index": index,
                            "extrinsic_id": "100-\(index)", "hash": tx(index), "section": "assets", "method": "transfer",
                            "signer": address, "success": index == 4 ? 0 : 1,
                            "args_json": String(decoding: try JSONEncoder().encode(args), as: UTF8.self)]
                }
                return ["data": signed, "page": 1, "totalPages": 1, "total": signed.count]
            }
            if url.path.hasPrefix("/history/transfers/") {
                let summaries: [[String: Any]] = [1, 2, 3].map { index in
                    ["block": 100, "extrinsic_id": "100-\(index)", "hash": tx(index), "time": "29/11/2026 19:38:12",
                     "assetId": NetworkServices.soraXorAssetID, "from": index == 1 ? peer : address, "to": index == 1 ? address : peer]
                }
                return ["data": summaries]
            }
            if url.path == "/search" {
                let hash = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value
                if hash == tx(4) {
                    return ["type": "extrinsic", "data": ["block": 100, "hash": tx(4), "extrinsic_id": "100-4",
                            "time": "29/11/2026 19:38:12", "success": 0, "signer": address, "section": "assets", "method": "transfer"]]
                }
                return ["type": "extrinsic", "data": ["block": 100, "hash": tx(1), "extrinsic_id": "100-1", "time": "29/11/2026 19:38:12"]]
            }
            let index = try XCTUnwrap(Int(url.lastPathComponent))
            let sender = index == 1 ? peer : address, receiver = index == 1 ? address : peer
            let args = ["assetId": NetworkServices.soraXorAssetID, "from": sender, "to": receiver, "amount": "\(index).000000000000000000"]
            return ["block": 100, "hash": tx(index), "section": "assets", "method": "transfer", "signer": sender, "success": index == 4 ? 0 : 1,
                    "args_json": String(decoding: try JSONEncoder().encode(args), as: UTF8.self)]
        }
    }

    func testPiAccountFeedPaginatesThroughSendsAndReceiptsWithoutArchiveRequests() async throws {
        let hosts = Locked<[String]>([])
        install(archive: false, hosts: hosts)
        let (service, wallet) = try await watch()
        var cursor: ActivityCursor?
        for index in [3, 2, 1] {
            let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
            XCTAssertTrue(page.unavailable.isEmpty)
            XCTAssertEqual(page.items.compactMap(\.hash), [tx(index)])
            cursor = page.nextCursor
            if index != 1 { XCTAssertNotNil(cursor) }
        }
        XCTAssertNil(cursor)
        XCTAssertEqual(Set(hosts.value), ["pi.soramitsu.io"])
    }

    func testPiOutageSwitchesToSoraMetricsForTheWholePageIncludingDetails() async throws {
        let hosts = Locked<[String]>([])
        install(pi: false, explorerSigner: true, hosts: hosts)
        let (service, wallet) = try await watch()
        let page = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertEqual(hosts.value.first, "pi.soramitsu.io")
        XCTAssertEqual(Set(hosts.value.dropFirst()), ["sorametrics.org"])
        XCTAssertEqual(page.items.compactMap(\.hash), [tx(4), tx(3), tx(2), tx(1)])
        XCTAssertEqual(page.items.map(\.direction), [.outgoing, .outgoing, .outgoing, .incoming])
        XCTAssertEqual(page.items.map(\.status), [.failed, .success, .success, .success])
        XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
    }

    func testHealthyPiHandlesBothKnownAndUnknownHashWithoutBackupRequests() async throws {
        let hosts = Locked<[String]>([])
        install(explorerSigner: true, hosts: hosts)
        let (service, wallet) = try await watch()
        let chain = try Catalog.chain(.soraMainnet)
        let exact = try await service.soraHistoryByHash(tx(1), chain: chain, wallet: wallet, address: address)
        XCTAssertEqual(exact.first?.item?.hash, tx(1))
        let missing = try await service.soraHistoryByHash(tx(4), chain: chain, wallet: wallet, address: address)
        XCTAssertTrue(missing.isEmpty)
        XCTAssertEqual(hosts.value, ["pi.soramitsu.io", "pi.soramitsu.io"])
    }

    func testLiveWatchOnlyAccountWithAutomaticFailover() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let (service, wallet) = try await watch(live: true)
        let boundary = HistoryBoundary(timestamp: 1_796_000_000, id: "", block: 28_552_227)
        let start = try HistoryPosition(wallet: wallet, filter: [xor], networks: [.init(chain: .soraMainnet, after: boundary)]).cursor()
        let sent = try await service.activity(of: wallet, assets: [xor], before: start, limit: 1)
        let next = try XCTUnwrap(sent.nextCursor)
        let received = try await service.activity(of: wallet, assets: [xor], before: next, limit: 1)
        let rows = sent.items + received.items
        XCTAssertEqual(rows.map(\.hash), [
            "0x6dde2d4bb09cf297a550cb9a14ab4fef3da78b1085c4a5bc70959a24c1606c15",
            "0x1357fb314d2b2b32a4879d0c38dad246259d5711ec045eda007464627a5dea8c"
        ])
        XCTAssertEqual(rows.map(\.direction), [.outgoing, .incoming])
        XCTAssertEqual(rows.map(\.amount.plainString), ["1", "3"])
        XCTAssertEqual(rows.first?.fee?.units, "100018412589707326")
        XCTAssertTrue(sent.unavailable.isEmpty && received.unavailable.isEmpty)
    }

    func testRecoveredPiStopsBackupLookupsOnAnOlderPageAndRefreshesFromPi() async throws {
        let (service, wallet) = try await watch()
        install(pi: false, explorerSigner: true)
        let first = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 1)
        let cursor = try XCTUnwrap(first.nextCursor)
        let hosts = Locked<[String]>([])
        install(explorerSigner: true, hosts: hosts)
        let older = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
        XCTAssertTrue(older.items.isEmpty)
        XCTAssertTrue(older.unavailable[.soraMainnet]?.contains("Refresh Activity") == true)
        let refreshed = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertTrue(refreshed.unavailable.isEmpty)
        XCTAssertEqual(refreshed.items.compactMap(\.hash), [tx(3), tx(2), tx(1)])
        XCTAssertEqual(hosts.value, ["pi.soramitsu.io", "pi.soramitsu.io"])
    }

    func testExplorerSignerPagesPreserveFailedSendsAndReceiptsDuringPiOutage() async throws {
        let hosts = Locked<[String]>([])
        install(pi: false, explorerSigner: true, hosts: hosts)
        let (service, wallet) = try await watch()
        var cursor: ActivityCursor?
        for index in [4, 3, 2, 1] {
            let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            XCTAssertEqual(page.items.compactMap(\.hash), [tx(index)])
            XCTAssertEqual(page.items.first?.status, index == 4 ? .failed : .success)
            XCTAssertEqual(page.items.first?.direction, index == 1 ? .incoming : .outgoing)
            cursor = page.nextCursor
            if index != 1 { XCTAssertNotNil(cursor) }
        }
        XCTAssertNil(cursor)
        XCTAssertEqual(hosts.value.first, "pi.soramitsu.io")
        XCTAssertEqual(hosts.value.filter { $0 == "pi.soramitsu.io" }.count, 4)
        XCTAssertTrue(hosts.value.contains("sorametrics.org"))
    }

    func testPiCursorCannotEnterADifferentlyOrderedArchiveFeed() async throws {
        install()
        let (service, wallet) = try await watch()
        let first = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        XCTAssertEqual(first.items.compactMap(\.hash), [tx(3)])
        let cursor = try XCTUnwrap(first.nextCursor)
        let hosts = Locked<[String]>([])
        install(pi: false, explorerSigner: true, hosts: hosts)
        let older = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 10)
        XCTAssertNotNil(older.unavailable[.soraMainnet])
        XCTAssertTrue(older.items.isEmpty)
        XCTAssertEqual(Set(hosts.value), ["pi.soramitsu.io"])
        let refreshed = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
        XCTAssertTrue(refreshed.unavailable.isEmpty)
        XCTAssertEqual(refreshed.items.compactMap(\.hash), [tx(4), tx(3), tx(2), tx(1)])
    }
}
