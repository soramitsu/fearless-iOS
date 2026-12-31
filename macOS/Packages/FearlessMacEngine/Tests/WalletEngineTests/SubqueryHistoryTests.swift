import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SubqueryHistoryTests: XCTestCase {
    func testProviderRequestsKeysetAndMapsNativeAndAssetTransfers() async throws {
        let chain = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot Asset Hub" })
        let url = try XCTUnwrap(URL(string: "https://history.example"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let network = NetworkServices(store: EngineStore(configuration: .default), session: session)
        let wallet = WalletID()

        EngineStubURLProtocol.install { request in
            XCTAssertEqual(request.url, url)
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try EngineStubURLProtocol.body(request)
            let query = try XCTUnwrap(body["query"] as? String)
            XCTAssertTrue(query.contains("orderBy:[TIMESTAMP_DESC, ID_DESC]"))
            XCTAssertTrue(query.contains("address:{equalTo:$account}"))
            XCTAssertTrue(query.contains("extrinsicHash:{equalTo:$hash}"))
            XCTAssertTrue(query.contains("timestamp:{equalTo:$before}, id:{lessThan:$beforeID}"))
            let variables = try XCTUnwrap(body["variables"] as? [String: Any])
            XCTAssertEqual(variables["account"] as? String, "wallet")
            XCTAssertEqual(variables["limit"] as? Int, 5)
            XCTAssertEqual(variables["before"] as? String, "200")
            XCTAssertEqual(variables["beforeID"] as? String, "101-7-from")
            XCTAssertEqual(variables["hash"] as? String, "0x123")
            let data = Data("""
            {"data":{"historyElements":{"nodes":[
              {"id":"101-6-from","timestamp":"200","extrinsicHash":"0x123",
                "assetTransfer":{"from":"wallet","to":"other","amount":"1000000","fee":"5000000","assetId":"1337","success":false}},
              {"id":"100-8-to","timestamp":"199","extrinsicHash":"0x123",
                "transfer":{"from":"other","to":"wallet","amount":"123","success":true}},
              {"id":"100-7-to","timestamp":"199","extrinsicHash":"0x123",
                "transfer":{"from":"wallet","to":"wallet","amount":"456","success":true}},
              {"id":"100-7-from","timestamp":"199","extrinsicHash":"0x123",
                "transfer":{"from":"wallet","to":"wallet","amount":"456","success":true}},
              {"id":"100-5-to","timestamp":"199","assetTransfer":{"from":"other","to":"wallet","amount":"100","assetId":"99","success":true}}
            ]}}}
            """.utf8)
            return try JSONSerialization.jsonObject(with: data)
        }

        let rows = try await network.subqueryHistoryRows(
            chain, url: url, wallet: wallet, address: "wallet", hash: "0x123",
            after: HistoryBoundary(timestamp: 200, id: "101-7-from"), limit: 5
        )
        XCTAssertEqual(rows.map(\.key.id), ["101-6-from", "100-8-to", "100-7-to", "100-7-from", "100-5-to"])
        let items = rows.compactMap(\.item)
        XCTAssertEqual(items.map(\.direction), [.outgoing, .incoming, .selfTransfer])
        XCTAssertEqual(items.map(\.status), [.failed, .success, .success])
        let usdc = try XCTUnwrap(items.first)
        XCTAssertEqual(usdc.walletID, wallet)
        XCTAssertEqual(usdc.assetID, AssetID(chainID: chain.id, key: "asset:1337"))
        XCTAssertEqual(usdc.amount, TokenAmount(units: "1000000", decimals: 6))
        XCTAssertEqual(usdc.fee, TokenAmount(units: "5000000", decimals: 10))
        XCTAssertEqual(usdc.timestamp, Date(timeIntervalSince1970: 200))
        XCTAssertEqual(usdc.explorerURL, chain.explorer?.transactionURL(hash: "0x123"))
    }

    func testProviderRejectsGraphQLErrorsWithPartialData() async throws {
        let chain = try XCTUnwrap(Catalog.networks.first { $0.name == "Westend" })
        let url = try XCTUnwrap(URL(string: "https://history.example"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let network = NetworkServices(store: EngineStore(configuration: .default), session: session)
        EngineStubURLProtocol.install { _ in
            ["data": ["historyElements": ["nodes": []]], "errors": [["message": "Database unavailable"]]]
        }
        do {
            _ = try await network.subqueryHistoryRows(
                chain, url: url, wallet: WalletID(), address: "wallet", hash: nil, after: nil, limit: 1
            )
            XCTFail("Expected the indexer error to reach Activity.")
        } catch {
            XCTAssertEqual(error as? WalletError, .network("The history indexer is unavailable."))
        }
    }

    func testLiveSubqueryActivityReturnsKnownPublicTransferHistory() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var configuration = WalletEngineConfiguration.default
        configuration.storageDirectory = root
        configuration.keychainService = root.lastPathComponent
        let services = WalletEngineFactory.makeLiveServices(configuration: configuration)
        let accounts = [
            ("Polkadot Asset Hub", "14AtTfXgJ7vosCEi2kR9fb5eYsGoo1kaXVTSRCYrVwbwkNUJ"),
            ("Kusama Asset Hub", "HNZata7iMYWmk5RvZRTiAsSDhV8366zq2YGb3tLH5Upf74F"),
            ("Westend", "5CoK4Jsp47RP5zzMQ3AseaznD3mNaXYDN8fkRaGFfgYs1fip")
        ]
        let chains = await services.catalog.chains()
        for (name, address) in accounts {
            let asset = try XCTUnwrap(chains.first { $0.name == name }).nativeAssetID
            let wallet = try await services.wallets.addWallet(
                name: name, source: .watchOnly(substrateAddress: address, evmAddress: nil)
            )
            let page = try await services.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 2)
            XCTAssertTrue(page.unavailable.isEmpty, "\(name) \(page.unavailable)")
            XCTAssertTrue(page.localOnly.isEmpty, name)
            XCTAssertTrue(page.items.contains { $0.assetID == asset && $0.hash != nil }, name)
            if let cursor = page.nextCursor {
                let older = try await services.activity.activity(
                    of: wallet.id, assets: [asset], before: cursor, limit: 2
                )
                XCTAssertTrue(older.unavailable.isEmpty, "\(name) \(older.unavailable)")
                XCTAssertTrue(Set(page.items.map(\.id)).isDisjoint(with: older.items.map(\.id)), name)
            }
        }
    }
}
