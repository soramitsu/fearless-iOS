import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraIndexedCallsTests: XCTestCase {
    func testHashQueryUsesOnlyPiForAllBatchLegsAndForAnUnknownHash() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        let service = NetworkServices(store: store, session: session, soraHistoryProvider: { .pi })
        let chain = try Catalog.chain(.soraMainnet), wallet = WalletID()
        let account = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ", peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
        let known = "0x" + String(repeating: "b", count: 64), unknown = "0x" + String(repeating: "a", count: 64)
        let hosts = Locked<[String]>([])
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            hosts.mutate { $0.append(url.host ?? "") }
            guard url.host == "pi.soramitsu.io" else { throw URLError(.unsupportedURL) }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let hash = query.first { $0.name == "hash" }?.value
            if hash == unknown { return SoraHistoryFixture.emptyPi }
            XCTAssertEqual(hash, known)
            let cursor = query.first { $0.name == "after" }?.value
            let sent = cursor == nil
            if !sent { XCTAssertEqual(cursor, "opaque+cursor/=") }
            let edge: [String: Any] = ["cursor": sent ? "opaque+cursor/=" : "end", "node": ["hash": known, "block": 100,
                "ordinal": sent ? 3 : 2, "timestamp": 1730000000, "from": sent ? account : peer, "to": sent ? peer : account,
                "amount": sent ? "1000000000000000000" : "3000000000000000000", "fee": sent ? "123" as Any : NSNull(), "success": true]]
            return SoraHistoryFixture.piPage([edge], more: sent)
        }
        let rows = try await service.soraHistoryByHash(known, chain: chain, wallet: wallet, address: account).compactMap(\.item)
        XCTAssertEqual(rows.map(\.direction), [.outgoing, .incoming])
        XCTAssertEqual(rows.map(\.amount.plainString), ["1", "3"])
        XCTAssertEqual(rows.map { $0.fee?.units }, ["123", nil])
        let empty = try await service.soraHistoryByHash(unknown, chain: chain, wallet: wallet, address: account)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(hosts.value, Array(repeating: "pi.soramitsu.io", count: 3))
    }
}
