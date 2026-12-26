import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Assets on one Substrate network used to fetch the finalized head, the
/// runtime version and the runtime code hash each on their own: three
/// round trips per asset before any balance could be read.
extension TransferReviewTests {
    func testAssetsOfOneNetworkShareTheFinalizedBlockAndRuntime() async throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        _ = try await selectHTTPS(chain)
        let wallet = try await store.addWallet(name: "Fixture", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur", evmAddress: nil
        ))
        let storage = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(
            Bundle.module.url(forResource: "storage", withExtension: "json")
        ))) as? [String: Any])
        let account = try XCTUnwrap((storage["system"] as? [String: String])?["value"])
        let block = self.block
        let calls = Locked<[String: Int]>([:])
        let storageBlocks = Locked<Set<String>>([])
        install { method, params in
            calls.mutate { $0[method, default: 0] += 1 }
            switch method {
            case "chain_getBlockHash": return "0x" + snapshot.genesis
            case "chain_getFinalizedHead": return block
            case "state_getRuntimeVersion": return ["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion]
            case "state_getStorageHash": return snapshot.codeHash
            case "state_getStorage":
                if let at = params.last as? String { storageBlocks.mutate { $0.insert(at) } }
                return account
            default: throw URLError(.unsupportedURL)
            }
        }
        let assets = Catalog.networks.first { $0.id == chain }?.assets.map { AssetID(chainID: chain, key: $0.key) } ?? []
        XCTAssertEqual(assets.count, 3)
        // Decode the bundled runtime first (slow in a debug build), so the
        // 15-second balance deadline measures the refresh alone.
        _ = try await network.runtime(chain, block: block)
        calls.mutate { $0 = [:] }
        storageBlocks.mutate { $0 = [] }
        let results = await network.balances(of: wallet.id, assets: assets)
        let native = try XCTUnwrap(results[.native(chain)]?.get())
        XCTAssertEqual(native.assetID, .native(chain))
        let counts = calls.value
        XCTAssertEqual(counts["chain_getFinalizedHead"], 1, "\(counts)")
        XCTAssertEqual(counts["state_getRuntimeVersion"], 1, "\(counts)")
        XCTAssertEqual(counts["state_getStorageHash"], 1, "\(counts)")
        XCTAssertEqual(storageBlocks.value, [block], "every asset reads the same block")

        // One asset on a network keeps its own read, as before.
        calls.mutate { $0 = [:] }
        let single = await network.balances(of: wallet.id, assets: [.native(chain)])
        XCTAssertNotNil(try single[.native(chain)]?.get())
        XCTAssertEqual(calls.value["chain_getFinalizedHead"], 1)
        XCTAssertEqual(calls.value["state_getRuntimeVersion"], 1)
    }

    func testASharedRuntimeFailureFailsEachAssetOfThatNetworkOnly() async throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        let bsc = ChainID("eip155:56")
        _ = try await selectHTTPS(chain)
        _ = try await selectHTTPS(bsc)
        let wallet = try await store.addWallet(name: "Fixture", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur",
            evmAddress: "0x" + String(repeating: "11", count: 20)
        ))
        let block = self.block
        install { method, _ in
            switch method {
            case "chain_getBlockHash": return "0x" + snapshot.genesis
            case "chain_getFinalizedHead": return block
            case "state_getRuntimeVersion": return ["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion]
            case "state_getStorageHash": return "0x" + String(repeating: "ee", count: 32)
            case "eth_chainId": return "0x38"
            case "eth_getBalance": return "0x2a"
            default: throw URLError(.unsupportedURL)
            }
        }
        let assets = (Catalog.networks.first { $0.id == chain }?.assets.map { AssetID(chainID: chain, key: $0.key) } ?? []) + [.native(bsc)]
        let results = await network.balances(of: wallet.id, assets: assets)
        for asset in assets where asset.chainID == chain {
            XCTAssertThrowsError(try results[asset]?.get()) { error in
                XCTAssertEqual(error as? WalletError, .network("Runtime code differs from the bundled snapshot."))
            }
        }
        XCTAssertEqual(try results[.native(bsc)]?.get().total.units, "42")
    }
}
