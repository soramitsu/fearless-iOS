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

    private func watch() async throws -> (NetworkServices, WalletID) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        return (NetworkServices(store: store, session: session), wallet.id)
    }

    private func tx(_ index: Int) -> String { "0x" + String(repeating: String(index), count: 64) }

    // All three transfers share one block. Pi discovers the two sends in order
    // 3, 2. The archive lists receipt 1 and the same sends in event order 2, 3.
    private func install(pi: Bool = true, archive: Bool = true, explorerSigner: Bool = false) {
        EngineStubURLProtocol.install { [self] request in
            let url = try XCTUnwrap(request.url)
            let unavailable = EngineStubURLProtocol.Response(status: 503, body: ["error": "temporarily unavailable"])
            if url.host == "pi.soramitsu.io" {
                let body = try EngineStubURLProtocol.body(request)
                // Always fail hash enrichment, independently of signer discovery.
                guard pi, (body["query"] as? String)?.contains("WalletXorAccount") == true else { return unavailable }
                let variables = try XCTUnwrap(body["variables"] as? [String: Any])
                let indices = [3, 2].filter { index in
                    guard let cursor = variables["after"] as? String, let previous = Int(cursor) else { return true }
                    return index < previous
                }
                let limit = try XCTUnwrap(variables["first"] as? Int)
                let edges: [[String: Any]] = indices.prefix(limit).map { index in
                    let node: [String: Any] = ["id": tx(index), "type": "CALL", "module": "assets", "method": "transfer",
                                               "blockHeight": 100, "timestamp": 1795977492, "address": address,
                                               "data": ["assetId": NetworkServices.soraXorAssetID, "from": address, "to": peer, "amount": String(index)],
                                               "networkFee": "100", "execution": ["success": true]]
                    return ["cursor": String(index), "node": node]
                }
                return ["data": ["indexerCapabilities": ["genesisHash": "0x" + ChainID.soraMainnet.rawValue,
                                                         "historyReady": true, "indexedBlock": 100],
                                 "historyElements": ["edges": edges, "pageInfo": ["hasNextPage": indices.count > limit]]]]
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
            let index = try XCTUnwrap(Int(url.lastPathComponent))
            let sender = index == 1 ? peer : address, receiver = index == 1 ? address : peer
            let args = ["assetId": NetworkServices.soraXorAssetID, "from": sender, "to": receiver, "amount": "\(index).000000000000000000"]
            return ["block": 100, "hash": tx(index), "section": "assets", "method": "transfer", "signer": sender, "success": index == 4 ? 0 : 1,
                    "args_json": String(decoding: try JSONEncoder().encode(args), as: UTF8.self)]
        }
    }

    func testSameBlockOppositeOrderWithFailedHashEnrichmentEmitsEachTransferExactlyOnce() async throws {
        install()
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
    }

    func testRecoveringProviderWaitsForRefreshAcrossEveryOlderPage() async throws {
        let (service, wallet) = try await watch()
        for piDown in [true, false] {
            install(pi: !piDown, archive: piDown)
            let order = piDown ? [1, 2, 3] : [3, 2]
            var cursor: ActivityCursor?
            for (position, index) in order.enumerated() {
                if position == 1 { install() }
                let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
                XCTAssertNotNil(page.unavailable[.soraMainnet])
                XCTAssertEqual(page.items.compactMap(\.hash), [tx(index)])
                cursor = page.nextCursor
                if position < order.count - 1 { XCTAssertNotNil(cursor) }
            }
            XCTAssertNil(cursor)
            let refreshed = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 10)
            XCTAssertTrue(refreshed.unavailable.isEmpty)
            XCTAssertEqual(Set(refreshed.items.compactMap(\.hash)), Set([tx(1), tx(2), tx(3)]))
            XCTAssertEqual(refreshed.items.count, 3)
        }
    }

    func testExplorerSignerPagesPreserveFailedSendsAndReceiptsDuringPiOutage() async throws {
        install(pi: false, explorerSigner: true)
        let (service, wallet) = try await watch()
        var cursor: ActivityCursor?
        for index in [4, 3, 2, 1] {
            // If the primary recovers, keep using the opaque cursor's original source.
            if index == 3 { install(explorerSigner: true) }
            let page = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 1)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            XCTAssertEqual(page.items.compactMap(\.hash), [tx(index)])
            XCTAssertEqual(page.items.first?.status, index == 4 ? .failed : .success)
            XCTAssertEqual(page.items.first?.direction, index == 1 ? .incoming : .outgoing)
            cursor = page.nextCursor
            if index != 1 { XCTAssertNotNil(cursor) }
        }
        XCTAssertNil(cursor)
    }

    func testPiCursorResumesAtExactExtrinsicWhenTheNextPageUsesTheExplorer() async throws {
        install()
        let (service, wallet) = try await watch()
        let first = try await service.activity(of: wallet, assets: [xor], before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        XCTAssertEqual(first.items.compactMap(\.hash), [tx(3)])
        let cursor = try XCTUnwrap(first.nextCursor)
        install(pi: false, explorerSigner: true)
        let older = try await service.activity(of: wallet, assets: [xor], before: cursor, limit: 10)
        XCTAssertTrue(older.unavailable.isEmpty, "\(older.unavailable)")
        XCTAssertEqual(Set(older.items.compactMap(\.hash)), Set([tx(2), tx(1)]))
        XCTAssertEqual(older.items.count, 2)
        XCTAssertNil(older.nextCursor)
    }
}
