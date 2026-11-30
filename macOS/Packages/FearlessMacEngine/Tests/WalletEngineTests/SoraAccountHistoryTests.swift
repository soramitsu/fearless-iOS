import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraAccountHistoryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let account = "cnTJtbfLU1ujNKGLh9rSTW7iZQPu6kLhNVoTgrMx8hXSXDjpn"
    private let endpoint = URL(string: "https://pi.soramitsu.io/graphql")!

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func network(live: Bool = false) -> NetworkServices {
        let cfg = URLSessionConfiguration.ephemeral
        if !live { cfg.protocolClasses = [EngineStubURLProtocol.self] }
        let session = URLSession(configuration: cfg)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        return NetworkServices(store: store, session: session)
    }

    private func response(after: String?, ready: Bool = true) -> [String: Any] {
        let hash = "0x" + String(repeating: after == nil ? "b" : "a", count: 64)
        let payload = ["from": account, "to": "peer", "assetId": NetworkServices.soraXorAssetID, "amount": "0.000000000000000111"]
        let node: [String: Any] = ["id": hash, "type": "CALL", "module": "assets", "method": "transfer", "address": account,
                                   "blockHeight": 42, "timestamp": 1701, "data": payload, "networkFee": "4242", "execution": ["success": true]]
        let capabilities: [String: Any] = ["genesisHash": "0x" + ChainID.soraMainnet.rawValue, "historyReady": ready, "indexedBlock": 43]
        let edges: [[String: Any]] = [["cursor": after == nil ? "first" : "second", "node": node]]
        return ["data": ["indexerCapabilities": capabilities,
                         "historyElements": ["edges": edges, "pageInfo": ["hasNextPage": after == nil]]]]
    }

    func testPiAccountQueryUsesSignerAndExactXorFilterWithOpaqueEdgeCursor() async throws {
        let chain = try Catalog.chain(.soraMainnet)
        EngineStubURLProtocol.install { [self] request in
            XCTAssertEqual(request.url, endpoint)
            let body = try EngineStubURLProtocol.body(request), variables = try XCTUnwrap(body["variables"] as? [String: Any])
            let filter = try XCTUnwrap(variables["filter"] as? [String: Any])
            XCTAssertEqual((filter["address"] as? [String: String])?["equalTo"], account)
            XCTAssertEqual((filter["module"] as? [String: String])?["equalTo"], "assets")
            XCTAssertEqual((filter["method"] as? [String: String])?["equalTo"], "transfer")
            XCTAssertEqual((filter["data"] as? [String: [String: String]])?["contains"]?["assetId"], NetworkServices.soraXorAssetID)
            XCTAssertEqual((filter["timestamp"] as? [String: Int])?["lessThanOrEqualTo"], 1701)
            return response(after: variables["after"] as? String)
        }
        let service = network()
        let rows = try await service.soraAccountCalls(address: account, chain: chain, url: endpoint, after: nil, through: 1701, limit: 2)
        XCTAssertEqual(rows.map(\.cursor), ["first", "second"])
        XCTAssertEqual(rows.map(\.call.amount.units), ["111", "111"])
        XCTAssertEqual(rows.map(\.call.fee?.units), ["4242", "4242"])
        let next = try await service.soraAccountCalls(address: account, chain: chain, url: endpoint, after: "first", through: 1701, limit: 1)
        XCTAssertEqual(next.first?.call.hash, rows.last?.call.hash)
    }

    func testPiRejectsIndexThatCannotServeHistory() async throws {
        EngineStubURLProtocol.install { [self] _ in response(after: nil, ready: false) }
        do {
            _ = try await network().soraAccountCalls(address: account, chain: Catalog.chain(.soraMainnet), url: endpoint,
                                                     after: nil, through: nil, limit: 10)
            XCTFail("Incomplete index declared an account history page")
        } catch let error as WalletError {
            guard case .network = error else { return XCTFail("\(error)") }
        }
    }

    func testLivePiAccountReadsTwoIndependentXorCallsWithEdgeCursors() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let service = network(live: true), chain = try Catalog.chain(.soraMainnet)
        let first = try await service.soraAccountCalls(address: account, chain: chain, url: endpoint,
                                                      after: nil, through: 1_795_959_906, limit: 1)
        let cursor = try XCTUnwrap(first.first?.cursor)
        let next = try await service.soraAccountCalls(address: account, chain: chain, url: endpoint,
                                                     after: cursor, through: 1_795_959_906, limit: 1)
        XCTAssertEqual((first + next).map(\.call.hash), [
            "0x843c580a1d9ee90227349ed0257baa7b1d378b83178eacd7e091e619ae251522",
            "0xa21e4e220db877ceb655e6d4951ed168a48deff66dd26d14d21a7e55c23f4c33"
        ])
        XCTAssertEqual((first + next).map(\.call.amount.plainString), ["0.23", "0.10001"])
    }
}
