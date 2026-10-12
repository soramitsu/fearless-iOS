import XCTest
import SSFModels
@testable import fearless

final class SendNetworkSwitchTests: XCTestCase {
    func testSwitchCandidatesUseApprovedIdentitiesOnly() throws {
        let assets = try SendNetworkFixture.assets()
        let source = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let impostor = ChainAsset(chain: source.chain, asset: AssetModel(id: "impostor", name: "Tether", symbol: "USDT", precision: 6))
        let members = SendNetworkSelection.members(for: source, among: assets + [impostor])
        XCTAssertEqual(members.count, 3)
        XCTAssertTrue(members.allSatisfy { CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == "usdt" })
        XCTAssertFalse(members.contains { $0.assetKey == impostor.assetKey })
    }

    func testSameSymbolOnTargetNetworkNeverOverridesCuratedMember() throws {
        let assets = try SendNetworkFixture.assets()
        let members = assets.filter { CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == "usdt" }
        let source = try XCTUnwrap(members.first)
        let target = try XCTUnwrap(members.last)
        target.chain.assets.insert(AssetModel(id: "fake-usdt", name: "Tether", symbol: target.asset.symbol, precision: target.asset.precision))
        XCTAssertEqual(SendNetworkSelection.member(for: source, on: target.chain)?.assetKey, target.assetKey)
    }

    func testUngroupedAssetAndMissingCatalogNeverSwitchByTicker() throws {
        let assets = try SendNetworkFixture.assets()
        let original = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let other = try XCTUnwrap(assets.first { $0.chain.name == "Polkadot AssetHub" && $0.asset.symbol.lowercased() == "usdt" })
        let empty = CanonicalTokenGroupCatalog(data: nil, testnets: .bundled)
        XCTAssertEqual(SendNetworkSelection.members(for: original, among: [original, other], catalog: empty).map(\.assetKey), [original.assetKey])
        XCTAssertNil(SendNetworkSelection.member(for: original, on: other.chain, catalog: empty))
        XCTAssertEqual(SendNetworkSelection.member(for: original, on: original.chain, catalog: empty)?.assetKey, original.assetKey)
    }

    func testNoMemberOnTargetReturnsNoSelection() throws {
        let assets = try SendNetworkFixture.assets()
        let source = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let kusama = try XCTUnwrap(assets.first { $0.chain.name == "Kusama" })
        XCTAssertNil(SendNetworkSelection.member(for: source, on: kusama.chain))
    }
}

enum SendNetworkFixture {
    static func assets() throws -> [ChainAsset] {
        let url = try XCTUnwrap(Bundle(for: SendNetworkSwitchTests.self).url(forResource: "chains_v13_20261009", withExtension: "json", subdirectory: "Registry"))
        let data = try Data(contentsOf: url)
        let chains = try JSONDecoder().decode([ChainModel].self, from: ChainSyncService.coerceChainsPayloadForCompatibility(data))
        return chains.flatMap(\.chainAssets) + UniversalWalletRegistry.appOwnedProductionChains.flatMap(\.chainAssets)
    }
}
