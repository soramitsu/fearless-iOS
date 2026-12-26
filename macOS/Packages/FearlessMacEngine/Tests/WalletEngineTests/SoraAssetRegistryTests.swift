import Foundation
import IrohaCrypto
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

/// Leave the TLS WebSocket handshake to the real loopback transport.
private final class WhitelistFixtureURLProtocol: EngineStubURLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url == SoraAssetRegistry.whitelistURL }
}

final class SoraAssetRegistryTests: XCTestCase {
    private let mint = "0x" + String(repeating: "af", count: 32)
    private let block = "0x" + String(repeating: "42", count: 32)

    func testCompleteBundledSnapshotAndLegacyWalletIDs() throws {
        let registry = SoraAssetRegistry.bundled
        XCTAssertEqual(registry.height, 0x1b3b6ab)
        XCTAssertEqual(registry.tokens.count, 273)
        XCTAssertEqual(registry.byWalletID.count, 273)
        XCTAssertEqual(registry.tokens.filter { $0.decimals == 0 }.count, 0)
        XCTAssertEqual(registry.tokens.filter { $0.symbol == "XOR" }.count, 1)
        for token in registry.tokens {
            XCTAssertEqual(PolkaswapAsset.currencyID(for: token.assetID), token.id)
            XCTAssertEqual(token.assetID.isNative, token.id == PolkaswapAsset.xor.id)
        }
        let token = try XCTUnwrap(PolkaswapAsset(id: mint.uppercased().replacingOccurrences(of: "0X", with: "0x"),
                                                symbol: "XOR", name: "Foreign XOR", decimals: 6))
        XCTAssertEqual(token.id, mint)
        XCTAssertEqual(token.assetID, AssetID(chainID: .soraMainnet, key: "sora:" + mint))
        XCTAssertNil(PolkaswapAsset(id: mint.replacingOccurrences(of: "af", with: "-0"), symbol: "X", name: "X", decimals: 6))
        XCTAssertNil(PolkaswapAsset(id: mint, symbol: "X", name: "X", decimals: -1))
        XCTAssertEqual(registry.tokens.first?.name, "1M XOR")
        XCTAssertNil(registry.tokens.first { $0.symbol == "PRUSD" })
        let indivisible = try XCTUnwrap(PolkaswapAsset(id: mint, symbol: "UNIT", name: "Unit", decimals: 0))
        let amount = try XCTUnwrap(TokenAmount(units: "1", decimals: 0))
        XCTAssertThrowsError(try PolkaswapRequest(walletID: WalletID(), input: indivisible, output: .xor,
                                                  amount: amount, slippageBps: 50).checkedInput())
    }

    func testDiscoveryPersistencePrecisionAndReviewedDex() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let chain = ChainID.soraMainnet
        let runtime = try XCTUnwrap(MetadataSnapshot.all.first { $0.genesis == chain.rawValue })
        let asset = try XCTUnwrap(PolkaswapAsset(id: mint, symbol: "XOR", name: "Six decimal XOR", decimals: 6))
        let impostor = try XCTUnwrap(PolkaswapAsset(id: "0x" + String(repeating: "bc", count: 32), symbol: "XOR", name: asset.name, decimals: 6))
        let precisionMismatch = try XCTUnwrap(PolkaswapAsset(id: "0x" + String(repeating: "de", count: 32),
                                                             symbol: "UNIT", name: "Unit", decimals: 8))
        let listed = PolkaswapAsset.builtIns + [asset]
        let rows = (listed + [impostor, precisionMismatch]).map { token in
            ["asset_id": token.id, "symbol": token.id == asset.id ? "ISSUER" : token.symbol,
             "name": token.id == asset.id ? "Issuer label" : token.name, "precision": String(token.decimals)]
        }
        let head = block
        let server = try CovM3RPCServer(tls: true) { method, params, id in
            let reply = { (value: Any) in [CovM3RPCServer.result(id, value)] }
            switch method {
            case "chain_getBlockHash": return reply("0x" + chain.rawValue)
            case "chain_getFinalizedHead": return reply(head)
            case "chain_getHeader": return reply(["number": "0x1b3b6ac"])
            case "assets_listAssetInfos": return reply(rows)
            case "assets_listAssetIds": return reply(rows.compactMap { $0["asset_id"] })
            case "assets_getAssetInfo": return reply(rows.first { $0["asset_id"] == params.first as? String } as Any? ?? NSNull())
            case "dexManager_listDEXIds": return reply([0, 4, 1, 2])
            case "liquidityProxy_quote":
                switch params.first as? Int {
                case 0: return reply(NSNull())
                case 1: return reply(["amount": "1000000000000000000"])
                default: return reply(["amount": "2000000000000000000"])
                }
            case "state_getRuntimeVersion": return reply(["specVersion": runtime.specVersion, "transactionVersion": runtime.transactionVersion])
            case "state_getStorageHash": return reply(runtime.codeHash)
            case "system_accountNextIndex": return reply(1)
            case "payment_queryInfo": return reply(["partialFee": "7"])
            case "assets_usableBalance": return reply(["balance": "5000000"])
            case "author_submitAndWatchExtrinsic":
                return [CovM3RPCServer.result(id, "local"), CovM3RPCServer.notification("local", "invalid")]
            case "author_unwatchExtrinsic": return reply(true)
            default: return [CovM3RPCServer.error(id, message: method)]
            }
        }
        defer { server.stop() }
        let url = try await server.start()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WhitelistFixtureURLProtocol.self]
        let session = URLSession(configuration: config, delegate: CovM3LoopbackTrust(), delegateQueue: nil)
        let whitelist: [[String: Any]] = listed.map {
            ["address": $0.id, "symbol": $0.symbol, "name": $0.name, "decimals": $0.decimals]
        }
        EngineStubURLProtocol.install { req in
            XCTAssertEqual(req.url, SoraAssetRegistry.whitelistURL)
            return whitelist + [["address": precisionMismatch.id, "symbol": "UNIT", "name": "Unit", "decimals": 18],
                                ["address": "0x" + String(repeating: "dc", count: 32),
                                 "symbol": "OFF", "name": "Missing on-chain", "decimals": 18]]
        }
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: session))
        let network = NetworkServices(store: store, session: session)
        try await store.editPreferences {
            $0.custom[chain.rawValue] = [ChainNode(name: "Registry fixture", url: url, isCustom: true)]
            $0.selected[chain.rawValue] = url
        }
        let password = "Registry-Fixture-Only123"
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Fixture", source: .seed(hex: String(repeating: "46", count: 32),
                                                                              ecosystem: .substrate, options: .standard))
        async let first = network.assets()
        async let second = network.assets()
        let lists = try await (first, second)
        XCTAssertEqual(lists.0, lists.1)
        XCTAssertEqual(lists.0.count, 4)
        XCTAssertEqual(server.params(of: "assets_listAssetInfos").count, 1)
        XCTAssertFalse(lists.0.contains(impostor))
        XCTAssertFalse(lists.0.contains { $0.id == precisionMismatch.id })
        let freshNetwork = NetworkServices(store: store, session: session)
        let restored = await Catalog(network: freshNetwork).assets()
        let displayed = try XCTUnwrap(restored.first { $0.id == asset.assetID })
        XCTAssertEqual(displayed.decimals, 6)
        XCTAssertNil(displayed.priceID)
        XCTAssertNil(displayed.tokenIconName)
        let input = try XCTUnwrap(TokenAmount(decimalString: "1.25", decimals: 6, locale: Locale(identifier: "en_US")))
        let request = PolkaswapRequest(walletID: wallet.id, input: asset, output: .val, amount: input, slippageBps: 50)
        let quote = try await network.quote(request)
        XCTAssertEqual(quote.dexID, 2, "tied outputs choose the lower DEX ID")
        XCTAssertEqual(quote.expectedOutput.plainString, "2")
        XCTAssertEqual(quote.minimumOutput.plainString, "1.99")
        XCTAssertEqual(server.params(of: "liquidityProxy_quote").count, 4)
        XCTAssertTrue(server.params(of: "liquidityProxy_quote").allSatisfy { $0[1] as? String == asset.id && $0[3] as? String == "1250000" })
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(quote, approval: .password(password)) { stages.append(stage) }
        XCTAssertEqual(stages.first, .signed)
        XCTAssertEqual(server.params(of: "liquidityProxy_quote").last?.first as? Int, 2)
        let hex = try XCTUnwrap(server.params(of: "author_submitAndWatchExtrinsic").first?.first as? String)
        XCTAssertTrue(hex.contains("1a0002000000" + String(asset.id.dropFirst(2)) + String(PolkaswapAsset.val.id.dropFirst(2)) + "00d01213"))
        do {
            _ = try await network.quote(.init(walletID: wallet.id, input: impostor, output: .val, amount: input, slippageBps: 50))
            XCTFail("Accepted an unlisted token with an identical symbol and precision")
        } catch { XCTAssertTrue(error.localizedDescription.contains("whitelist")) }
        let rejectedAsset = try XCTUnwrap(PolkaswapAsset(id: mint, symbol: "XOR", name: asset.name, decimals: 18))
        do {
            _ = try await network.quote(.init(walletID: wallet.id, input: rejectedAsset, output: .val,
                                              amount: XCTUnwrap(TokenAmount(units: "1", decimals: 18)), slippageBps: 50))
            XCTFail("Accepted a different precision for this ID")
        } catch { XCTAssertTrue(error.localizedDescription.contains("details changed")) }
        EngineStubURLProtocol.install { _ in
            EngineStubURLProtocol.Response(status: 503, body: [])
        }
        do { _ = try await freshNetwork.assets(); XCTFail("Accepted a failed whitelist refresh") }
        catch { XCTAssertTrue(error.localizedDescription.contains("whitelist")) }
        let offline = await freshNetwork.cachedAssets()
        XCTAssertEqual(offline, lists.0)
        EngineStubURLProtocol.install { _ in Array(whitelist.prefix(3)) }
        server.setHandler { method, _, id in
            let value: Any
            switch method {
            case "chain_getBlockHash": value = "0x" + chain.rawValue
            case "chain_getFinalizedHead": value = head
            case "chain_getHeader": value = ["number": "0x1b3b6ad"]
            case "assets_listAssetInfos": value = [rows[0]]
            case "assets_listAssetIds": value = rows.compactMap { $0["asset_id"] }
            default: return [CovM3RPCServer.error(id, message: method)]
            }
            return [CovM3RPCServer.result(id, value)]
        }
        do { _ = try await freshNetwork.assets(); XCTFail("Accepted a truncated registry") }
        catch { XCTAssertTrue(error.localizedDescription.contains("incomplete")) }
        let retained = await freshNetwork.catalogRegistry().byWalletID[asset.assetID]
        XCTAssertEqual(retained, asset)
        server.setHandler { method, _, id in
            let value: Any
            switch method {
            case "chain_getBlockHash": value = "0x" + chain.rawValue
            case "chain_getFinalizedHead": value = head
            case "chain_getHeader": value = ["number": "0x1b3b6ad"]
            case "assets_listAssetInfos": value = rows
            case "assets_listAssetIds": value = rows.compactMap { $0["asset_id"] }
            default: return [CovM3RPCServer.error(id, message: method)]
            }
            return [CovM3RPCServer.result(id, value)]
        }
        let reduced = try await network.assets(refresh: true)
        XCTAssertEqual(reduced, PolkaswapAsset.builtIns)
        let afterRestart = await NetworkServices(store: store, session: session).cachedAssets()
        XCTAssertEqual(afterRestart, reduced)
    }
    func testPagedBalancesSkipUnlistedHoldingsAndRejectIncompleteValues() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = ChainID.soraMainnet
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.genesis == id.rawValue })
        let runtime = try SubstrateRuntime(data: snapshot.bytes(for: snapshot.codeHash), spec: snapshot.specVersion,
                                           transaction: snapshot.transactionVersion)
        let address = "cnWHXYTKQwMV96ZuTKbqTA23FuPcmWjrDyLNzCXYL92G9tmtm"
        let account = try SS58AddressFactory().accountId(fromAddress: address, type: XCTUnwrap(Catalog.chain(id).prefix))
        let tokens = Array(SoraAssetRegistry.bundled.tokens.dropFirst().prefix(134))
        let requested = tokens.map(\.assetID)
        let held = try tokens.prefix(129).map { try runtime.storage("Tokens", "Accounts", keys: [account, $0.currencyID]).key }
        let otherKey = try runtime.storage("Tokens", "Accounts", keys: [account, Data(repeating: 0xa3, count: 32)]).key
        let keys = (held + [otherKey]).sorted()
        let block = self.block
        let value = "0x" + ["64", "07", "14"].map { $0 + String(repeating: "00", count: 15) }.joined()
        func handler(complete: Bool) -> CovM3RPCServer.Handler {
            { method, params, request in
                let result: Any
                switch method {
                case "chain_getBlockHash": result = "0x" + id.rawValue
                case "chain_getFinalizedHead": result = block
                case "state_getRuntimeVersion": result = ["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion]
                case "state_getStorageHash": result = snapshot.codeHash
                case "state_getKeysPaged":
                    let prefix = params[0] as? String ?? ""
                    let cursor = params[2] as? String ?? prefix
                    XCTAssertEqual(params[3] as? String, block)
                    XCTAssertTrue(keys.allSatisfy { $0.hasPrefix(prefix) })
                    result = Array(keys.filter { $0 > cursor }.prefix(params[1] as? Int ?? 0))
                case "state_queryStorageAt":
                    let wanted = params[0] as? [String] ?? []
                    XCTAssertFalse(wanted.contains(otherKey))
                    XCTAssertEqual(params[1] as? String, block)
                    result = [["block": block, "changes": (complete ? wanted[...] : wanted.dropLast()).map { [$0, value] }]]
                default: return [CovM3RPCServer.error(request, message: method)]
                }
                return [CovM3RPCServer.result(request, result)]
            }
        }
        let server = try CovM3RPCServer(tls: true, handler: handler(complete: true))
        defer { server.stop() }
        let url = try await server.start()
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: session))
        let network = NetworkServices(store: store, session: session)
        try await store.editPreferences {
            $0.custom[id.rawValue] = [ChainNode(name: "Fixture", url: url, isCustom: true)]
            $0.selected[id.rawValue] = url
        }
        try await store.initialize(password: "Registry-Fixture-Only123")
        let wallet = try await store.addWallet(name: "Holder", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        let balances = await network.balances(of: wallet.id, assets: requested)
        for (index, token) in tokens.enumerated() {
            let balance = try XCTUnwrap(balances[token.assetID]).get()
            XCTAssertEqual(balance.total.units, index < 129 ? "107" : "0")
            XCTAssertEqual(balance.transferable.units, index < 129 ? "80" : "0")
            XCTAssertEqual(balance.locked.units, index < 129 ? "27" : "0")
            XCTAssertEqual(balance.total.decimals, token.decimals)
        }
        XCTAssertEqual(server.params(of: "state_getKeysPaged").count, 2)
        XCTAssertEqual(server.params(of: "state_queryStorageAt").count, 2)
        server.setHandler(handler(complete: false))
        let failed = await network.balances(of: wallet.id, assets: requested)
        XCTAssertEqual(failed.count, requested.count)
        XCTAssertTrue(failed.values.allSatisfy {
            if case .failure = $0 { return true }
            return false
        })
    }
}
