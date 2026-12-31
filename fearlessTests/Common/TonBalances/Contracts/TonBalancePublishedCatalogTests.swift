import Foundation
import SSFModels
import XCTest
@testable import fearless

/// The published chain lists name the TON coin with `tonType`, not `type`.
@MainActor
final class TonBalancePublishedCatalogTests: TonBalanceTestCase {
    private static let lists = ["production/chains/v13/chains.json", "development/chains/v13/chains_dev.json"]

    func testPublishedListsMarkTonAsTheNetworksOwnCoin() throws {
        for list in Self.lists {
            let ton = try publishedTon(in: list)
            XCTAssertEqual(ton.chainAssetType, .normal, list)
        }
    }

    func testPublishedTonEntryReadsTheAccountBalanceForThePortfolio() async throws {
        for list in Self.lists {
            let ton = try publishedTon(in: list).asset
            let fixture = try fixture(assets: [ton], chainId: "-239")
            let values = try await fixture.all()
            XCTAssertEqual((values[try fixture.asset(ton.id).chainAssetId] ?? nil)?.data.sendAvailable, 100, list)
            try await assertCached(100, id: ton.id, native: true, fixture: fixture)
        }
    }

    func testPublishedTonEntryReadsTheAccountBalanceForItsDetailsPage() async throws {
        for list in Self.lists {
            let ton = try publishedTon(in: list).asset
            let fixture = try fixture(assets: [ton], chainId: "-239")
            let info = try await fixture.subject.fetchAccountInfo(for: fixture.asset(ton.id), wallet: fixture.wallet)
            XCTAssertEqual(info?.data.sendAvailable, 100, list)
            try await assertCached(100, id: ton.id, native: true, fixture: fixture)
        }
    }

    func testListEntryForAJettonIsReadAsAToken() throws {
        XCTAssertEqual(try decodedType(["tonType": "jetton"]), .xcm)
    }

    func testAnExplicitTypeStillWinsOverTheTonType() throws {
        XCTAssertEqual(try decodedType(["type": "xcm", "tonType": "normal"]), .xcm)
    }

    func testAnUnknownOrMissingTonTypeLeavesTheTypeUnset() throws {
        XCTAssertNil(try decodedType(["tonType": "nft"]))
        XCTAssertNil(try decodedType([:]))
    }

    /// Releases up to 4.2.7 stored the TON row without a type. It must work before the next list download.
    func testARowStoredByAnEarlierReleaseStillReadsTheBalance() async throws {
        let stored = AssetModel(
            id: "TON", name: "Synthetic TON", symbol: "TON", precision: 9, isUtility: true, isNative: true
        )
        let fixture = try fixture(assets: [stored])
        let single = try await fixture.native()
        XCTAssertEqual(single?.data.sendAvailable, 100)

        let all = try await fixture.all()
        XCTAssertEqual((all[try fixture.asset().chainAssetId] ?? nil)?.data.sendAvailable, 100)

        let asset = try fixture.asset()
        let subset = try await fixture.subset([asset])
        XCTAssertEqual((subset[asset.uniqueKey(accountId: TonBalanceModels.account)] ?? nil)?.data.sendAvailable, 100)
    }

    private func publishedTon(in list: String) throws -> ChainAsset {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        // The steps the app takes with a downloaded list.
        let data = try ChainSyncService.coerceChainsPayloadForCompatibility(
            Data(contentsOf: root.appendingPathComponent("remote-config/" + list))
        )
        let chains = try ChainSyncService.sanitizingRemoteChains(JSONDecoder().decode([ChainModel].self, from: data))
        let chain = try XCTUnwrap(chains.first { $0.chainId == "-239" }, list)
        return try XCTUnwrap(chain.utilityChainAssets().first, list)
    }

    private func decodedType(_ fields: [String: Any]) throws -> SubstrateAssetType? {
        let entry = ["id": "ton", "name": "toncoin", "symbol": "ton", "precision": 9]
            .merging(fields) { _, field in field }
        return try JSONDecoder().decode(AssetModel.self, from: JSONSerialization.data(withJSONObject: entry)).type
    }
}
