import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraAccountHistoryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let account = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ"
    private let peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
    private let transactionHash = "0x" + String(repeating: "a", count: 64)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func service() -> NetworkServices {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        return NetworkServices(store: store, session: session, soraHistoryProvider: { .pi })
    }

    func testRejectsUnprovenCoverageAndInvalidTransferLegs() async throws {
        let service = service(), chain = try Catalog.chain(.soraMainnet)
        let endpoint = try XCTUnwrap(chain.history.flatMap { URL(string: $0.url) })
        let state = SoraFeedPosition(provider: .pi, feed: .pi, throughBlock: 100)
        let node: [String: Any] = ["hash": transactionHash, "block": 99, "ordinal": 0, "timestamp": 1730000000, "from": peer, "to": account,
                                   "amount": "3000000000000000000", "success": true]
        let badNodes: [[String: Any]] = [["amount": "3.0"], ["amount": "340282366920938463463374607431768211456"],
                                         ["to": peer], ["fee": "17"], ["success": false], ["block": 101], ["hash": "bad"], ["ordinal": -1]]
        let edge: [String: Any] = ["node": node, "cursor": "A"]
        let valid = SoraHistoryFixture.piPage([edge], more: false)
        var invalidPages = badNodes.map { override in
            SoraHistoryFixture.piPage([["node": node.merging(override) { _, b in b }, "cursor": "A"]], more: false)
        }
        for change: [String: Any] in [["complete": false], ["fromBlock": 2], ["throughBlock": 101],
                                      ["genesisHash": "another-genesis"], ["edges": [edge, edge]],
                                      ["hasNextPage": true, "edges": []]] {
            invalidPages.append(valid.merging(change) { _, b in b })
        }
        for invalid in invalidPages {
            EngineStubURLProtocol.install { _ in invalid }
            do {
                _ = try await service.soraPiAccountPage(chain, url: endpoint, wallet: WalletID(), address: account, state: state, limit: 10)
                XCTFail("Accepted malformed Pi account history")
            } catch {}
        }
    }

    func testSnapshotIsPinnedWhenOtherNetworksConsumeTheFirstPage() async throws {
        let service = service(), chain = try Catalog.chain(.soraMainnet), wallet = WalletID()
        let endpoint = try XCTUnwrap(chain.history.flatMap { URL(string: $0.url) })
        let queries = Locked<[[String: String]]>([])
        EngineStubURLProtocol.install { [self] request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, "/xor-history/v1/accounts/" + account)
            let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            queries.mutate { $0.append(query) }
            return SoraHistoryFixture.piPage([["cursor": "opaque+/=", "node": ["hash": transactionHash, "from": peer, "to": account,
                    "ordinal": 3, "success": true, "fee": NSNull(), "timestamp": 1730000000, "block": 200, "amount": "111"]]], more: false, through: 201)
        }
        let batch = try await service.soraPiAccountPage(chain, url: endpoint, wallet: wallet, address: account,
                                                        state: .init(provider: .pi, feed: .pi), limit: 20)
        let head = try XCTUnwrap(batch.rows.first)
        let anchored = try XCTUnwrap(HistoryBoundary.through(head.key).soraAfter)
        _ = try await service.soraPiAccountPage(chain, url: endpoint, wallet: wallet, address: account, state: anchored, limit: 2)
        XCTAssertEqual(queries.value, [["first": "20"], ["first": "2", "throughBlock": "201"]])
        XCTAssertEqual(head.item?.id, "\(chain.id.rawValue)/\(transactionHash)/3")
        XCTAssertEqual(head.item?.amount.units, "111")
    }
}
