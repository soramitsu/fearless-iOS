import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraLargeHistoryTests: XCTestCase {
    // Mainnet block 6,371,247 has 3,885 extrinsics. Its archived account feed
    // sorts transfer hashes in descending order within the block.
    private final class Indexer {
        let oldBlock: Int64 = 6_371_247
        let count = 3_885
        let address = "cnWU3xha8EbGcVGAdtRpJHtCQ42BxJfcBmcmPr467snuGP5X1"
        let peer = "cnVCeCMz5uiFLWHXX8Rz43P7Ca6FBxJY6U77NzbYKU9j6zEjL"
        let lock = NSLock()
        var inserted = false
        var listings = 0
        var details = 0

        func transaction(_ number: Int) -> String {
            "0x" + String(repeating: "0", count: 56) + String(format: "%08x", number)
        }

        private func listing(_ id: Int) -> [String: Any] {
            let hash = transaction(id), new = id > count
            return ["hash": hash, "extrinsic_id": hash, "block": new ? oldBlock + 1 : oldBlock,
                    "time": new ? "27/07/2022 19:20:48" : "27/07/2022 19:20:42",
                    "assetId": NetworkServices.soraXorAssetID, "from": address, "to": peer, "amount": "0.0000"]
        }

        func respond(_ request: URLRequest) throws -> Any {
            let url = try XCTUnwrap(request.url)
            if url.host == "pi.soramitsu.io" { throw URLError(.cannotConnectToHost) }
            if url.path.hasPrefix("/history/extrinsics/") { return SoraHistoryFixture.emptySigner }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func parameter(_ name: String) -> String? { query.first { $0.name == name }?.value }
            if url.path == "/search" {
                let hash = try XCTUnwrap(parameter("q")), id = try XCTUnwrap(Int(hash.suffix(8), radix: 16))
                let args = ["assetId": NetworkServices.soraXorAssetID, "from": address, "to": peer,
                            "amount": String(format: "0.%018ld", id)]
                let detail: [String: Any] = ["hash": hash, "extrinsic_id": "\(oldBlock)-\(id)", "block": id > count ? oldBlock + 1 : oldBlock,
                                             "section": "assets", "method": "transfer", "success": 1,
                                             "args_json": String(decoding: try JSONEncoder().encode(args), as: UTF8.self)]
                lock.withLock { details += 1 }
                return ["type": "extrinsic", "data": detail] as [String: Any]
            }
            XCTAssertEqual(url.path, "/history/transfers/" + address)
            let limit = try XCTUnwrap(Int(parameter("limit") ?? ""))
            XCTAssertTrue((1...32).contains(limit))
            let top = lock.withLock { listings += 1; return inserted ? count + 1 : count }
            let first: Int
            if let token = parameter("before") {
                let fields = token.components(separatedBy: "-")
                guard fields.count == 3, let block = Int64(fields[0]) else { throw URLError(.badURL) }
                if fields[2] == "0" {
                    first = block > oldBlock + 1 ? top : block == oldBlock + 1 ? count : 0
                } else {
                    first = try XCTUnwrap(Int(fields[2].suffix(8), radix: 16)) - 1
                }
            } else { first = top }
            let ids = Array(stride(from: first, to: max(0, first-limit), by: -1))
            let next: Any = ids.last.map { $0 > 1 ? "\(oldBlock)-0-\(transaction($0))" as Any : NSNull() } ?? NSNull()
            return ["data": ids.map(listing), "next_before": next] as [String: Any]
        }
    }

    func testSameBlockPagesAreBoundedAndStableAcrossANewHeadAndChangedLimit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let indexer = Indexer()
        EngineStubURLProtocol.install(indexer.respond)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: root, keychainService: root.lastPathComponent, urlSession: session))
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: indexer.address, evmAddress: nil))
        let service = NetworkServices(store: store, session: session)
        let xor = AssetID.native(.soraMainnet)
        var cursor: ActivityCursor?
        var received: [String] = []
        for limit in [1, 1, 3] {
            let page = try await service.activity(of: wallet.id, assets: [xor], before: cursor, limit: limit)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            XCTAssertEqual(page.items.count, limit)
            received += page.items.compactMap(\.hash)
            cursor = try XCTUnwrap(page.nextCursor)
            indexer.lock.withLock { indexer.inserted = true }
        }
        XCTAssertEqual(received, (0..<5).map { indexer.transaction(indexer.count - $0) })
        let (lists, details) = indexer.lock.withLock { (indexer.listings, indexer.details) }
        XCTAssertLessThanOrEqual(lists, 9)
        XCTAssertLessThanOrEqual(details, 32)
    }
}
