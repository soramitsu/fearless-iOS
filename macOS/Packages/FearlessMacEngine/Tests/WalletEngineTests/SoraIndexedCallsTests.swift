import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraIndexedCallsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let endpoint = URL(string: "https://pi.soramitsu.io/graphql")!
    private let genesis = "0x" + ChainID.soraMainnet.rawValue

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func network() -> NetworkServices {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent,
                                                     urlSession: session))
        return NetworkServices(store: store, session: session)
    }

    private func row(hash: String, amount: String = "5261.353029006782141470", asset: String = NetworkServices.soraXorAssetID) -> [String: Any] {
        ["id": hash, "type": "CALL", "module": "assets", "method": "transfer", "blockHeight": 120,
         "timestamp": 1_795_977_492, "execution": ["success": true], "address": "sender", "networkFee": "41",
         "data": ["from": "sender", "to": "recipient", "assetId": asset, "amount": amount]]
    }

    private func response(_ rows: [[String: Any]], genesis: String, historyReady: Bool = true) -> [String: Any] {
        ["data": ["indexerCapabilities": ["genesisHash": genesis, "historyReady": historyReady, "indexedBlock": 125],
                  "historyElements": ["nodes": rows]]]
    }

    func testBulkReadKeepsOnlyRequestedDirectXorCallsWithExactUnits() async throws {
        let ids = (1...8).map { "0x" + String(repeating: String($0), count: 64) }
        let valid = row(hash: ids[0])
        let malformed = row(hash: ids[1], amount: "12,34")
        let otherAsset = row(hash: ids[2], asset: "other")
        var batch = row(hash: ids[3])
        batch["method"] = "batchAll"
        var unsigned = row(hash: ids[4])
        unsigned["address"] = "other signer"
        var future = row(hash: ids[5])
        future["blockHeight"] = 126
        // No node for ids[6], and ids[7] was never requested.
        let rows = [valid, malformed, otherAsset, batch, unsigned, future, row(hash: ids[7])]
        let requested = Array(ids.dropLast())
        EngineStubURLProtocol.install { request in
            XCTAssertEqual(request.url, self.endpoint)
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try EngineStubURLProtocol.body(request)
            let query = try XCTUnwrap(body["query"] as? String)
            XCTAssertTrue(query.contains("indexerCapabilities"))
            XCTAssertTrue(query.contains("historyElements"))
            let variables = try XCTUnwrap(body["variables"] as? [String: Any])
            let filter = try XCTUnwrap(variables["filter"] as? [String: [String: [String]]])
            XCTAssertEqual(filter["id"]?["in"], requested)
            XCTAssertEqual(variables["first"] as? Int, requested.count)
            return self.response(rows, genesis: self.genesis)
        }
        let calls = try await network().soraIndexedCalls(requested + [ids[0]], chain: Catalog.chain(.soraMainnet), url: endpoint)
        XCTAssertEqual(Array(calls.keys), [ids[0]])
        let call = try XCTUnwrap(calls[ids[0]])
        XCTAssertEqual(call.hash, ids[0])
        XCTAssertEqual(call.block, 120)
        XCTAssertEqual(call.timestamp, 1_795_977_492)
        XCTAssertEqual(call.from, "sender")
        XCTAssertEqual(call.to, "recipient")
        XCTAssertEqual(call.amount.units, "5261353029006782141470")
        XCTAssertEqual(call.fee?.units, "41")
        XCTAssertTrue(call.success)
        for malformed in ["1 2.3", "0.0000000000000000001", "1e18", "-1", ".1", "1."] {
            XCTAssertNil(SoraIndexedCall.amount(decimal: malformed), malformed)
        }
    }

    func testRejectsUnreadyOrWrongNetworkIndexEvenIfItReturnsRequestedHash() async throws {
        let id = "0x" + String(repeating: "1", count: 64)
        let chain = try Catalog.chain(.soraMainnet)
        for (genesis, ready) in [(genesis, false), ("0x" + String(repeating: "0", count: 64), true)] {
            EngineStubURLProtocol.install { _ in self.response([self.row(hash: id)], genesis: genesis, historyReady: ready) }
            do {
                _ = try await network().soraIndexedCalls([id], chain: chain, url: endpoint)
                XCTFail("Accepted calls from an unready or different chain")
            } catch let error as WalletError {
                guard case .network = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
    }
}
