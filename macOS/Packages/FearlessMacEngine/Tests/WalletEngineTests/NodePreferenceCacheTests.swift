import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Every RPC looks up the user's node choices. They used to be read from
/// nodes.json and decoded three to five times per call, through the store
/// actor that also runs the vault's scrypt: a three-asset Asset Hub refresh
/// read the file dozens of times.
extension TransferReviewTests {
    func testABalanceRefreshReadsNodePreferencesFromMemory() async throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        let selected = try await selectHTTPS(chain)
        let wallet = try await store.addWallet(name: "Fixture", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur", evmAddress: nil
        ))
        let storage = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(
            Bundle.module.url(forResource: "storage", withExtension: "json")
        ))) as? [String: Any])
        let account = try XCTUnwrap((storage["system"] as? [String: String])?["value"])
        let block = self.block
        let hosts = Locked<[String]>([])
        install { method, _ in
            hosts.mutate { $0.append(method) }
            switch method {
            case "chain_getBlockHash": return "0x" + snapshot.genesis
            case "chain_getFinalizedHead": return block
            case "state_getRuntimeVersion": return ["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion]
            case "state_getStorageHash": return snapshot.codeHash
            case "state_getStorage": return account
            default: throw URLError(.unsupportedURL)
            }
        }
        let assets = Catalog.networks.first { $0.id == chain }?.assets.map { AssetID(chainID: chain, key: $0.key) } ?? []
        XCTAssertEqual(assets.count, 3)
        // Decode the bundled runtime first (slow in a debug build), so the
        // 15-second balance deadline measures the refresh alone.
        _ = try await network.runtime(chain, block: block)
        hosts.mutate { $0 = [] }
        let readsBefore = await store.nodePreferenceReads
        let results = await network.balances(of: wallet.id, assets: assets)
        let reads = await store.nodePreferenceReads - readsBefore
        XCTAssertNotNil(try results[.native(chain)]?.get())
        XCTAssertGreaterThan(hosts.value.count, 5)
        XCTAssertEqual(reads, 0, "nodes.json reads during one refresh of \(hosts.value.count) RPCs")
        // The pinned node still routes every call.
        let routed = await network.selectedNode(for: chain)
        XCTAssertEqual(routed?.url, selected)
    }

    func testNodePreferencesFollowEditsErasureAndUnreadableFiles() async throws {
        let bsc = ChainID("eip155:56")
        let custom = try XCTUnwrap(URL(string: "https://bsc-custom.invalid/rpc"))
        install { method, _ in
            guard method == "eth_chainId" else { throw URLError(.unsupportedURL) }
            return "0x38"
        }
        let node = try await network.addCustomNode(name: "Custom", url: custom, for: bsc)
        await network.selectNode(node, for: bsc)
        var selected = await network.selectedNode(for: bsc)
        XCTAssertEqual(selected, node)
        await network.removeCustomNode(node, for: bsc)
        selected = await network.selectedNode(for: bsc)
        XCTAssertNil(selected)
        var nodes = await network.nodes(for: bsc)
        XCTAssertFalse(nodes.contains(node))

        // An unreadable file falls back to the defaults and is read again next time.
        try Data("not json".utf8).write(to: directory.appendingPathComponent("nodes.json"))
        let reopened = EngineStore(configuration: .init(
            storageDirectory: directory, keychainService: UUID().uuidString, urlSession: .shared
        ))
        let reopenedNetwork = NetworkServices(store: reopened, session: .shared)
        nodes = await reopenedNetwork.nodes(for: bsc)
        XCTAssertEqual(nodes, try Catalog.chain(bsc).nodes)
        _ = await reopenedNetwork.nodes(for: bsc)
        let unreadable = await reopened.nodePreferenceReads
        XCTAssertEqual(unreadable, 2, "a failed read is not kept")
        try JSONEncoder().encode(NodePreferences(custom: [bsc.rawValue: [ChainNode(name: "Custom", url: custom, isCustom: true)]]))
            .write(to: directory.appendingPathComponent("nodes.json"))
        nodes = await reopenedNetwork.nodes(for: bsc)
        XCTAssertTrue(nodes.contains { $0.url == custom })

        _ = try await network.addCustomNode(name: "Custom", url: custom, for: bsc)
        nodes = await network.nodes(for: bsc)
        XCTAssertTrue(nodes.contains { $0.url == custom })
        try await store.eraseAllData()
        nodes = await network.nodes(for: bsc)
        XCTAssertFalse(nodes.contains { $0.url == custom }, "erasing forgets the kept preferences")
    }
}

/// A value shared with the stub protocol's thread.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value { lock.withLock { stored } }

    func mutate(_ change: (inout Value) -> Void) {
        lock.withLock { change(&stored) }
    }
}
