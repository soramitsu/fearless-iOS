import Foundation
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

final class PolkaswapTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let password = "Local-Test-Password2026"
    private let head = "0x" + String(repeating: "12", count: 32)

    override func tearDownWithError() throws {
        try removeStorage(directory)
    }

    private func request(_ id: WalletID = WalletID(), input: PolkaswapAsset = .val, output: PolkaswapAsset = .pswap,
                         units: String = "100", slippage: UInt16 = 50) throws -> PolkaswapRequest {
        try PolkaswapRequest(walletID: id, input: input, output: output,
                             amount: XCTUnwrap(TokenAmount(units: units, decimals: 18)), slippageBps: slippage)
    }

    func testInputAndSoraAssetIdentifiers() throws {
        XCTAssertEqual(try request().checkedInput(), 100)
        for invalid in try [request(input: .pswap), request(units: "0"), request(slippage: 0),
                            request(slippage: 501), request(units: "340282366920938463463374607431768211456")] {
            XCTAssertThrowsError(try invalid.checkedInput())
        }
        XCTAssertEqual(PolkaswapAsset.xor.assetID, .native(.soraMainnet))
        XCTAssertEqual(PolkaswapAsset.val.assetID.key, "sora:VAL")
        XCTAssertEqual(PolkaswapAsset.xor.currencyID, SubstrateRuntime.soraXor)
        XCTAssertEqual(PolkaswapAsset.val.currencyID.toHex(), "020004" + String(repeating: "00", count: 29))
        XCTAssertEqual(PolkaswapAsset.pswap.currencyID.toHex(), "020005" + String(repeating: "00", count: 29))
    }

    // All submits go to this TLS loopback server. Its signed call bytes and dispatch event
    // are checked against the bundled SORA 2 runtime metadata.
    func testReviewSignAndTrackSwapWithExactLimits() async throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.genesis == ChainID.soraMainnet.rawValue })
        let block = head
        var submitted = ""
        // ORML AccountData<Balance>: free, reserved, frozen (three little-endian u128s).
        let tokenFunds = "0x" + ["64", "07", "14"].map { $0 + String(repeating: "00", count: 15) }.joined()
        func handler(amount: String = "199", fee: String = "7", balance: String = "100000", details: [String: Any] = [:]) -> CovM3RPCServer.Handler {
            { method, params, id in
                let reply = { (value: Any) in [CovM3RPCServer.result(id, value)] }
                switch method {
                case "chain_getBlockHash": return reply("0x" + snapshot.genesis)
                case "chain_getFinalizedHead": return reply(block)
                case "chain_getHeader": return reply(["number": "0x10"])
                case "state_getRuntimeVersion": return reply(["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion])
                case "state_getStorageHash": return reply(snapshot.codeHash)
                case "system_accountNextIndex": return reply(1)
                case "dexManager_listDEXIds": return reply([1, 2, 0, 3])
                case "assets_getAssetInfo":
                    let token = PolkaswapAsset.builtIns.first { $0.id == params.first as? String }
                    guard let token else { return reply(NSNull()) }
                    return reply(["asset_id": token.id, "symbol": token.symbol, "name": token.name, "precision": String(token.decimals)])
                case "liquidityProxy_quote":
                    guard params.first as? Int == 0 else { return reply(NSNull()) }
                    return reply(details.merging(["amount": amount]) { _, amount in amount })
                case "payment_queryInfo": return reply(["partialFee": fee])
                case "assets_usableBalance": return reply(["balance": balance])
                case "author_submitAndWatchExtrinsic":
                    submitted = params.first as? String ?? ""
                    return [CovM3RPCServer.result(id, "swap"), CovM3RPCServer.notification("swap", ["inBlock": block]),
                            CovM3RPCServer.notification("swap", ["finalized": block])]
                case "author_unwatchExtrinsic": return reply(true)
                case "chain_getBlock": return reply(["block": ["header": ["parentHash": block], "extrinsics": [submitted]]])
                case "state_getStorage":
                    let key = params.first as? String ?? ""
                    return reply(key.hasPrefix("0x26aa394eea5630e07c48ae0c9558cef7") ?
                                 "0x04" + String(repeating: "00", count: 12) : tokenFunds)
                default: return [CovM3RPCServer.error(id, message: method)]
                }
            }
        }
        let server = try CovM3RPCServer(tls: true, handler: handler())
        defer { server.stop() }
        let url = try await server.start()
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: session))
        let network = NetworkServices(store: store, session: session, tracking: .init(evmDeadline: 3, substrateDeadline: 3, firstDelay: 0.01, maximumDelay: 0.1))
        try await store.editPreferences {
            $0.custom[snapshot.genesis] = [ChainNode(name: "Fixture", url: url, isCustom: true)]
            $0.selected[snapshot.genesis] = url
        }
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Fixture", source: .seed(hex: String(repeating: "46", count: 32),
                                                                             ecosystem: .substrate, options: .init(substrateCryptoType: .ed25519)))
        let request = try request(wallet.id)
        let tokens = await Catalog().assets().filter { $0.chainID == .soraMainnet }
        XCTAssertEqual(tokens.prefix(3).map(\.symbol), ["XOR", "VAL", "PSWAP"])
        XCTAssertEqual(tokens.count, SoraAssetRegistry.bundled.tokens.count)
        let val = try XCTUnwrap(tokens.first(where: { $0.symbol == "VAL" }))
        XCTAssertFalse(val.isStablecoin)
        XCTAssertEqual(val.kind, .substrateAsset(id: PolkaswapAsset.val.currencyID.toHex(includePrefix: true)))
        let account = try await store.address(of: wallet.id, on: .soraMainnet)
        let tokenBalance = try await network.funds(val.id, address: account, at: block)
        XCTAssertEqual(tokenBalance.free, 100)
        XCTAssertEqual(tokenBalance.total, 107)
        XCTAssertEqual(tokenBalance.transferable, 80)
        let runtime = try await network.runtime(.soraMainnet, block: block)
        let destination = Data(repeating: 1, count: 32)
        let send = try runtime.builder(dest: destination, asset: val.id, amount: 5, keepAlive: false,
                                       context: .init(sender: destination, nonce: 1, height: 16, block: block))
        let encoded = try runtime.encode(send, crypto: .ed25519, signature: Data(repeating: 0, count: 64))
        XCTAssertTrue(encoded.toHex().hasSuffix("1501" + request.input.currencyID.toHex() + destination.toHex()
                                               + "05" + String(repeating: "00", count: 15)))
        let quote = try await network.quote(request)
        XCTAssertEqual(quote.expectedOutput.units, "199")
        XCTAssertEqual(quote.minimumOutput.units, "199") // ceil(199 * 99.5%)
        XCTAssertEqual(quote.networkFee.units, "7")
        let params = try XCTUnwrap(server.params(of: "liquidityProxy_quote").first { $0.first as? Int == 0 })
        XCTAssertEqual(params[0] as? Int, 0)
        XCTAssertEqual(params[1] as? String, request.input.currencyID.toHex(includePrefix: true))
        XCTAssertEqual(params[2] as? String, request.output.currencyID.toHex(includePrefix: true))
        XCTAssertEqual(params[3] as? String, request.amount.units)
        XCTAssertEqual(params[4] as? String, "WithDesiredInput")
        XCTAssertEqual(params[5] as? [String], [])
        XCTAssertEqual(params[6] as? String, "Disabled")
        XCTAssertEqual(params[7] as? String, block)

        // What explains the price is optional and never stops a quote.
        XCTAssertNil(quote.outputWithoutImpact)
        XCTAssertNil(quote.priceImpact)
        XCTAssertNil(quote.liquidityFees)
        XCTAssertEqual(quote.route, [])
        let xor = PolkaswapAsset.xor.id, unnamed = "0x" + String(repeating: "ef", count: 32)
        server.setHandler(handler(details: ["amount_without_impact": "398", "fee": [xor: "3", request.input.id: "1", request.output.id: "0"],
                                            "route": [request.input.id.uppercased().replacingOccurrences(of: "0X", with: "0x"), xor, request.output.id]]))
        let explained = try await network.quote(request)
        XCTAssertEqual(explained.outputWithoutImpact?.units, "398")
        XCTAssertEqual(explained.priceImpact, 0.5)
        XCTAssertEqual(explained.liquidityFees?.map(\.asset), [.xor, request.input])
        XCTAssertEqual(explained.liquidityFees?.map(\.amount.units), ["3", "1"])
        XCTAssertEqual(explained.route, [request.input.id, xor, request.output.id])
        XCTAssertEqual(explained.minimumOutput, quote.minimumOutput)
        // Part of a fee must not pass for all of it.
        for fee in [[xor: "3", unnamed: "1"], [xor: "three"]] {
            server.setHandler(handler(details: ["amount_without_impact": "-1", "fee": fee, "route": "none"]))
            let partial = try await network.quote(request)
            XCTAssertEqual(partial.expectedOutput.units, "199")
            XCTAssertNil(partial.outputWithoutImpact)
            XCTAssertNil(partial.liquidityFees)
            XCTAssertEqual(partial.route, [])
        }
        server.setHandler(handler())

        func reject(_ review: PolkaswapQuote, _ expected: String, password: String) async {
            do {
                _ = try await network.submit(review, approval: .password(password))
                XCTFail("Unexpected submission")
            } catch { XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription) }
        }
        let altered = PolkaswapQuote(id: quote.id, request: request, expectedOutput: quote.expectedOutput,
                                     minimumOutput: .zero(decimals: 18), networkFee: quote.networkFee, expiresAt: quote.expiresAt)
        await reject(altered, "fresh", password: password)
        server.setHandler(handler(amount: "198"))
        await reject(quote, "fresh", password: password)
        server.setHandler(handler(fee: "8"))
        await reject(quote, "fee increased", password: password)
        server.setHandler(handler(balance: "9"))
        await reject(quote, "Insufficient VAL", password: password)
        server.setHandler(handler())
        await reject(quote, "password", password: "incorrect")
        XCTAssertTrue(server.params(of: "author_submitAndWatchExtrinsic").isEmpty)

        // An improved price must still sign the exact minimum shown for this quote.
        server.setHandler(handler(amount: "250"))
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(quote, approval: .password(password)) { stages.append(stage) }
        XCTAssertEqual(stages.first, .signed)
        XCTAssertEqual(stages.last, .finalized, String(describing: stages))
        let signed = try XCTUnwrap(server.params(of: "author_submitAndWatchExtrinsic").first?.first as? String)
        let expectedCall = "1a0000000000" + request.input.currencyID.toHex() + request.output.currencyID.toHex()
            + "0064" + String(repeating: "00", count: 15) + "c7" + String(repeating: "00", count: 17)
        // Independently signed by OpenSSL Ed25519 from the fixture seed, using spec 142, tx 134,
        // era(64,16), nonce 1, zero tip and the fixture finalized block.
        let signer = "ee93a4f66f8d16b819bb9beb9ffccdfcdc1412e87fee6a324c2a99a1e0e67148"
        let signature = "1b98ab11ededfd84818ed0265fe055425623b3ce4966cb51080e58501a03dbdf"
            + "32f7665c3021fff1b4a8238cd6e2ac92e69affba2ba32ca382f3ee5bf1531b09"
        XCTAssertEqual(signed, "0x3d0384" + signer + "00" + signature + "05010400" + expectedCall)
        let activity = try await store.localActivity(wallet.id)
        XCTAssertEqual(activity.first?.direction, .swap)
        XCTAssertEqual(activity.first?.assetID, request.input.assetID)
        XCTAssertEqual(activity.first?.status, .success)
        let legacyRows = try JSONDecoder().decode([ActivityItem].self, from: Data(contentsOf: directory.appendingPathComponent("activity.json")))
        XCTAssertEqual(legacyRows.first?.direction, .other)
        XCTAssertEqual(legacyRows.first?.title, activity.first?.title)
        await reject(quote, "fresh", password: password)
        let relocked = try await network.quote(request)
        await store.lock()
        try await store.unlock(.password(password))
        await reject(relocked, "fresh", password: password)
        XCTAssertEqual(server.params(of: "author_submitAndWatchExtrinsic").count, 1)
    }

    func testLiveReadOnlyQuote() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1", "Opt-in public SORA 2 quote")
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: .shared))
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Public fixture", source: .watchOnly(
            substrateAddress: "cnWHXYTKQwMV96ZuTKbqTA23FuPcmWjrDyLNzCXYL92G9tmtm", evmAddress: nil))
        let network = NetworkServices(store: store, session: .shared)
        let block = try await network.blockHash(.soraMainnet)
        let address = try await store.address(of: wallet.id, on: .soraMainnet)
        let assets = try await network.assets()
        XCTAssertTrue(assets.contains { $0.symbol == "CERES" })
        let allBalances = await network.balances(of: wallet.id, assets: assets.map(\.assetID))
        XCTAssertEqual(allBalances.count, assets.count)
        for token in assets {
            let balance = try XCTUnwrap(allBalances[token.assetID]).get()
            XCTAssertEqual(balance.total.decimals, token.decimals)
        }
        let syntheticUSD = try XCTUnwrap(assets.first { $0.id == "0x020008" + String(repeating: "00", count: 29) })
        let synthetic = try XCTUnwrap(assets.first { $0.id == "0x020009" + String(repeating: "00", count: 29) })
        let expanded = try await network.quote(request(wallet.id, input: syntheticUSD, output: synthetic, units: "1000000000000000000"))
        print("Live Polkaswap whitelist: " + String(assets.count) + " distinct token IDs and balances. XSTUSD → XST quote on DEX " + String(expanded.dexID))
        XCTAssertFalse(expanded.expectedOutput.isZero)
        for token in [PolkaswapAsset.val, .pswap] {
            let balance = try await network.funds(token.assetID, address: address, at: block)
            let expected = try await network.rpc(.soraMainnet, "assets_totalBalance", [address, token.currencyID.toHex(includePrefix: true), block])
            XCTAssertEqual(String(balance.total), (expected as? [String: String])?["balance"])
        }
        let quote = try await network.quote(request(wallet.id, input: .xor, output: .val, units: "1000000000000000000"))
        XCTAssertFalse(quote.expectedOutput.isZero)
        XCTAssertFalse(quote.networkFee.isZero)
        print("SORA 2 read-only: 1 XOR → " + quote.expectedOutput.plainString + " VAL. Minimum " + quote.minimumOutput.plainString
              + " VAL, estimated fee " + quote.networkFee.plainString + " XOR.")
        XCTAssertNotNil(quote.priceImpact)
        XCTAssertFalse(try XCTUnwrap(quote.liquidityFees).isEmpty)
        XCTAssertEqual(quote.route.first, PolkaswapAsset.xor.id)
        XCTAssertEqual(quote.route.last, PolkaswapAsset.val.id)
    }
}
