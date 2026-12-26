import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraExplorerAccountTests: XCTestCase {
    private let account = "alice", peer = "bob"
    private let url = URL(string: "https://archive.example")!
    private let xor = NetworkServices.soraXorAssetID
    private let other = "0x" + String(repeating: "9", count: 64)
    private func hash(_ index: Int) -> String { "0x" + String(format: "%064x", index) }
    private func row(_ index: Int, block: Int, direct: Bool = true, success: Int = 1) -> [String: Any] {
        ["block": block, "extrinsic_id": "\(block)-\(index)", "hash": hash(index), "signer": account,
         "section": direct ? "assets" : "utility", "method": direct ? "transfer" : "batch",
         "time": "29/11/2026 19:38:12", "success": success]
    }

    private func testNetwork() -> NetworkServices {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = EngineStore(configuration: .init(storageDirectory: dir, keychainService: dir.lastPathComponent, urlSession: session))
        return NetworkServices(store: store, session: session)
    }

    private func payload(_ obj: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: obj), as: UTF8.self)
    }

    func testFailedDirectCallsRetainExactArgumentsAndFeesAndNonXorIsExcluded() async throws {
        let records = [row(2, block: 100, success: 0), row(4, block: 100), row(1, block: 70)]
        EngineStubURLProtocol.install { [self] request in
            let path = try XCTUnwrap(request.url).path
            if path.hasPrefix("/history/extrinsics/") {
                return ["page": 1, "total": 3, "totalPages": 1, "data": records]
            }
            let index = try XCTUnwrap(Int((path as NSString).lastPathComponent))
            var detail = try XCTUnwrap(records.first { $0["hash"] as? String == hash(index) })
            detail["args_json"] = try payload(["assetId": index == 4 ? other : xor, "to": peer, "amount": "1.000000000000000001"])
            detail["events_json"] = try payload([["s": "xorFee", "m": "FeeWithdrawn", "d": [account, "12"]]])
            return detail
        }
        let service = testNetwork(), chain = try Catalog.chain(.soraMainnet)
        let first = try await service.soraExplorerAccountCalls(address: account, chain: chain, url: url, after: nil, through: nil, limit: 1)
        XCTAssertEqual(first.map(\.call.hash), [hash(2)])
        XCTAssertEqual(first.first?.call.amount.units, "1000000000000000001")
        XCTAssertEqual(first.first?.call.fee?.units, "12")
        XCTAssertEqual(first.first?.call.success, false)
        let rest = try await service.soraExplorerAccountCalls(address: account, chain: chain, url: url, after: first.first?.cursor, through: nil, limit: 4)
        XCTAssertEqual(rest.map(\.call.hash), [hash(1)])
    }

    func testSignerAndCompleteConsistentDetailAreRequired() throws {
        var detail = row(3, block: 25, success: 0)
        func decode() throws -> SoraIndexedCall? {
            try NetworkServices.soraDirectCall(JSONSerialization.data(withJSONObject: detail), hash: hash(3), block: 25,
                                                signer: account, succeeded: false, timestamp: 1700, search: false)
        }
        detail["args_json"] = "{}"
        XCTAssertThrowsError(try decode())
        detail["args_json"] = try payload(["assetId": "invalid", "to": peer, "amount": "1"])
        XCTAssertThrowsError(try decode())
        detail["args_json"] = try payload(["assetId": xor, "to": peer, "amount": "1"])
        detail["signer"] = "someone else"
        XCTAssertThrowsError(try decode())
    }

    func testNumberedPageShiftRetriesAndOrdersAllCallsInTheSplitBlock() async throws {
        let records = (0..<99).map { row(500 - $0, block: 1000 - $0, direct: false) } + [row(1, block: 100), row(2, block: 100)]
        let inserted = [row(600, block: 1100, direct: false)] + records
        var firstPageRequests = 0
        EngineStubURLProtocol.install { [self] request in
            let endpoint = try XCTUnwrap(request.url)
            if endpoint.path.hasPrefix("/history/extrinsics/") {
                let params = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems
                let page = try XCTUnwrap(Int(params?.first(where: { $0.name == "page" })?.value ?? ""))
                if page == 1 { firstPageRequests += 1 }
                let rows = page == 1 && firstPageRequests == 1 ? records : inserted
                return ["page": page, "total": rows.count, "totalPages": 2, "data": Array(rows.dropFirst((page - 1) * 100).prefix(100))]
            }
            let index = try XCTUnwrap(Int(endpoint.lastPathComponent))
            var detail = row(index, block: 100)
            detail["args_json"] = try payload(["assetId": xor, "to": peer, "amount": "2.0"])
            return detail
        }
        let service = testNetwork(), chain = try Catalog.chain(.soraMainnet)
        let calls = try await service.soraExplorerAccountCalls(address: account, chain: chain, url: url, after: nil, through: nil, limit: 2)
        XCTAssertEqual(firstPageRequests, 2)
        XCTAssertEqual(calls.map(\.call.hash), [hash(2), hash(1)])
        let next = try await service.soraExplorerAccountCalls(address: account, chain: chain, url: url, after: calls[0].cursor, through: nil, limit: 3)
        XCTAssertEqual(next.map(\.call.hash), [hash(1)])
    }
}
