import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class IrohaLedgerTests: XCTestCase {
    private let mainnet = "sorauﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private let testnet = "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private let minamotoXor = "6QkzMtaz7jvBUWnMcuqmR59X4JU2"
    private let tairaXor = "6TEAJqbb8oEPmLncoNiMRbLEK6tw"

    private static let publicRoute = [
        "Content-Type": "application/json; charset=utf-8", "X-Iroha-Route-Lane-Id": "0",
        "X-Iroha-Route-Dataspace-Id": "0", "X-Iroha-Routed-By": "local"
    ]

    private static func routed(_ body: Any) -> EngineStubURLProtocol.Response {
        .init(status: 200, body: body, headers: publicRoute)
    }

    func testAccountPagesRejectIncompleteProofAndUnconfirmedHistory() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: config))
        let address = testnet, xor = tairaXor
        let fanout = [
            "Content-Type": "application/json", "X-Iroha-Fanout-Routes-Attempted": "2",
            "X-Iroha-Fanout-Routes-Succeeded": "2", "X-Iroha-Fanout-Routes-Failed": "0",
            "X-Iroha-Fanout-Routes-Denied": "0", "X-Iroha-Fanout-Routes-Unavailable": "0",
            "X-Iroha-Fanout-Routes-Not-Found": "0"
        ]
        func install(_ headers: [String: String], result: Bool? = true) {
            EngineStubURLProtocol.install { request in
                switch request.url?.lastPathComponent {
                case "capabilities":
                    return ["network_id": "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774", "network_prefix": 369] as [String: Any]
                case xor: return ["id": xor, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
                case "assets":
                    return EngineStubURLProtocol.Response(status: 200, body: ["items": [], "next_cursor": NSNull()], headers: headers)
                case "history":
                    var row: [String: Any] = ["id": "test", "account_id": address, "timestamp_ms": 1700000000123,
                        "asset_definition_id": xor, "type": "TRANSFER", "status": "SUCCESS", "direction": "self", "amount": "1"]
                    if let result { row["result_ok"] = result }
                    return EngineStubURLProtocol.Response(status: 200, body: ["items": [row], "next_cursor": NSNull()], headers: headers)
                default: throw WalletError.unsupportedChain
                }
            }
        }
        for headers in [Self.publicRoute, fanout] {
            install(headers)
            _ = try await ledger.funds(address: address)
            let batch = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
            XCTAssertEqual(batch.rows.count, 1)
            XCTAssertFalse(batch.hasMore)
            var partial = headers
            partial["Content-Range"] = "bytes 0-99/200"
            install(partial)
            do {
                _ = try await ledger.funds(address: address)
                XCTFail("Accepted a ranged response with HTTP 200")
            } catch {}
            for key in headers.keys {
                var partial = headers
                partial.removeValue(forKey: key)
                install(partial)
                do {
                    _ = try await ledger.funds(address: address)
                    XCTFail("Accepted incomplete headers without " + key)
                } catch {}
            }
        }
        install(fanout.merging(["X-Iroha-Fanout-Routes-Succeeded": "1"]) { _, new in new })
        do {
            _ = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
            XCTFail("Accepted partial history")
        } catch {}
        for result: Bool? in [nil, false] {
            install(Self.publicRoute, result: result)
            do {
                _ = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
                XCTFail("Accepted ambiguous result")
            } catch {}
        }
    }

    func testReadOnlyPublicXorAccounts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_XOR_READS"] == "1")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for deployment in IrohaConnectNetwork.allCases {
            let ledger = IrohaLedger(deployment: deployment, session: session)
            let address = deployment == .taira ? testnet : mainnet
            let funds = try await ledger.funds(address: address)
            XCTAssertLessThanOrEqual(funds.free, funds.total)
            let page = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 10)
            for item in page.rows.compactMap(\.item) {
                XCTAssertEqual(item.assetID, .native(deployment.chainID))
            }
            print("Verified public XOR balance and activity on \(deployment.displayName)")
        }
    }

    func testAmountsAreExactAndNeverRounded() throws {
        XCTAssertEqual(try IrohaLedger.units("0.000000001"), 1)
        XCTAssertEqual(try IrohaLedger.units("9007199254740993.01").description, "9007199254740993010000000")
        for amount in ["0.0000000001", "01", "", ".1", "1.", "1e6", "-1", " 5", "1.2.3"] {
            XCTAssertThrowsError(try IrohaLedger.units(amount))
        }
    }

    func testPhraseWalletUsesAllFourNetworksWithSeparateSoraBalancesAndHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let app = WalletEngineFactory.makeLiveServices(configuration: .init(
            storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: URLSession(configuration: configuration)
        ))
        try await app.vault.initialize(password: "Fixture-Only-Wallet-Password")
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        let wallet = try await app.wallets.addWallet(name: "Four networks", source: .mnemonic(words: words, options: .standard))
        let chains = await app.catalog.chains()
        // The same public import12 vector used by the extension, iOS and Android.
        let expected: [ChainID: String] = [
            Catalog.bitcoinID: "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu",
            .solanaMainnet: "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk",
            IrohaConnectNetwork.taira.chainID: testnet,
            IrohaConnectNetwork.minamoto.chainID: mainnet
        ]
        for (id, expectedAddress) in expected {
            let chain = try XCTUnwrap(chains.first { $0.id == id })
            XCTAssertTrue(wallet.ecosystems.contains(chain.ecosystem))
            let address = try await app.wallets.address(of: wallet.id, on: id)
            XCTAssertEqual(address, expectedAddress)
        }
        for deployment in IrohaConnectNetwork.allCases {
            let id = deployment.chainID
            let asset = AssetID.native(id)
            let chain = try XCTUnwrap(chains.first { $0.id == id })
            XCTAssertEqual(chain.isTestnet, deployment == .taira)
            XCTAssertEqual(chain.ecosystem, .iroha)
            do {
                _ = try await app.wallets.receiveAddress(of: wallet.id, on: id)
                XCTFail("Unexpected deposit route for a portfolio-only account")
            } catch WalletError.unsupportedChain {}
            let address = try await app.wallets.address(of: wallet.id, on: id)
            XCTAssertEqual(address, deployment == .minamoto ? mainnet : testnet)
            XCTAssertTrue(deployment.accepts(address: address))
            XCTAssertFalse(deployment.accepts(address: deployment == .minamoto ? testnet : mainnet))
            let definition = deployment == .minamoto ? minamotoXor : tairaXor
            let genesis = deployment == .minamoto
                ? "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"
                : "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774"
            EngineStubURLProtocol.install { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertTrue(url.absoluteString.hasPrefix(deployment.rawValue + "/v1/"))
                switch url.lastPathComponent {
                case "capabilities": return ["network_id": genesis, "network_prefix": deployment.addressPrefix] as [String: Any]
                case definition: return ["id": definition, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
                case "assets":
                    XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, address)
                    return Self.routed(["items": [["account_id": address, "asset": definition, "scope": "global", "quantity": "2.123456789"]], "next_cursor": NSNull()] as [String: Any])
                case "history":
                    XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, address)
                    let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }
                    if cursor == nil { return Self.routed(["items": [], "next_cursor": "more"] as [String: Any]) }
                    let row: [String: Any] = ["id": "movement-1", "account_id": address, "timestamp_ms": 1700000000123,
                        "asset_definition_id": definition, "type": "TRANSFER", "status": "SUCCESS", "result_ok": true,
                        "direction": "self", "amount": "0.5", "tx_hash": String(repeating: "ab", count: 32), "block_height": 123,
                        "nexus_fee_receipt": ["version": 2, "source_id": String(repeating: "AB", count: 32), "block_height": 123,
                            "debit_source": ["kind": "account", "value": address], "fee_asset_id": definition, "fee_amount": "0.01"] as [String: Any]]
                    return Self.routed(["items": [row], "next_cursor": NSNull()] as [String: Any])
                default: throw WalletError.unsupportedChain
                }
            }
            let balances = await app.balances.balances(of: wallet.id, assets: [asset])
            XCTAssertEqual(try XCTUnwrap(balances[asset]).get().total.units, "2123456789")
            let page = try await app.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 10)
            XCTAssertTrue(page.unavailable.isEmpty)
            XCTAssertEqual(page.items.map(\.amount.units), ["500000000"])
            XCTAssertEqual(page.items.first?.assetID, asset)
            XCTAssertEqual(page.items.first?.fee?.units, "10000000")
            XCTAssertNil(page.nextCursor)
        }
    }

    func testSparseHistoryResumesBeforeOrAfterASingleRowPage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: config))
        let wallet = WalletID(), address = testnet, xor = tairaXor
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            switch url.lastPathComponent {
            case "capabilities":
                return ["network_id": "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774",
                        "network_prefix": 369] as [String: Any]
            case xor: return ["id": xor, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
            case "history":
                let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }
                let page = Int(cursor?.value ?? "0") ?? -1
                if (0..<6).contains(page) { return Self.routed(["items": [], "next_cursor": String(page + 1)] as [String: Any]) }
                let row: [String: Any] = ["id": String(page), "account_id": address, "timestamp_ms": 1700000000123 - page,
                    "asset_definition_id": xor, "type": "TRANSFER", "status": "SUCCESS", "result_ok": true,
                    "direction": "self", "amount": "1"]
                if page == 6 { return Self.routed(["items": [row], "next_cursor": "7"] as [String: Any]) }
                return Self.routed(["items": [row], "next_cursor": NSNull()] as [String: Any])
            default: throw WalletError.unsupportedChain
            }
        }
        let sparse = try await ledger.history(wallet: wallet, address: address, after: nil, limit: 2)
        XCTAssertTrue(sparse.hasMore)
        XCTAssertTrue(sparse.rows.compactMap(\.item).isEmpty)
        let first = try await ledger.history(wallet: wallet, address: address, after: sparse.rows.last?.key, limit: 2)
        let key = try XCTUnwrap(first.rows.first?.key)
        XCTAssertEqual(key.id, "6")
        let replay = try await ledger.history(wallet: wallet, address: address, after: .through(key), limit: 2)
        XCTAssertEqual(replay.rows.first?.key, key)
        let last = try await ledger.history(wallet: wallet, address: address, after: key, limit: 2)
        XCTAssertEqual(last.rows.first?.key.id, "7")
        XCTAssertFalse(last.hasMore)
    }

    func testWrongPrefixAndWrongDeploymentNeverQueryAnAccount() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .minamoto, session: URLSession(configuration: config))
        EngineStubURLProtocol.install { request in
            XCTAssertEqual(request.url?.path, "/v1/accounts/capabilities")
            return ["network_id": "different", "network_prefix": 753] as [String: Any]
        }
        for address in [testnet, mainnet] {
            do {
                _ = try await ledger.funds(address: address)
                XCTFail("Unexpected balance")
            } catch let error as WalletError {
                guard case .network = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
    }
}
