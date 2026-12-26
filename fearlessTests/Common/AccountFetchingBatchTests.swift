@testable import fearless
import SSFModels
import XCTest

final class AccountFetchingBatchTests: XCTestCase {
    func testBulkNormalAndTokenAccountsPreserveTheirIndependentValues() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        let first = try XCTUnwrap(assets.first)
        let second = try XCTUnwrap(assets.last)
        try fixture.put(first, json: fixture.normal)
        try fixture.put(second, json: ["free": "2500", "reserved": "0", "frozen": "10"])
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual((result[first] ?? nil)?.nonce, 3)
        XCTAssertEqual((result[first] ?? nil)?.data.free, 1000)
        XCTAssertEqual((result[second] ?? nil)?.data.free, 2500)
        XCTAssertEqual((result[second] ?? nil)?.data.frozen, 10)
        XCTAssertEqual(fixture.repository.bulkKeys, [try assets.map(fixture.key)])
    }

    func testMissingBulkRowsAreRepresentedAsUnavailableWithoutLosingAssetIdentity() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual(Set(result.keys), Set(assets))
        for asset in assets { XCTAssertNil(result[asset] ?? nil) }
    }

    func testPartialCacheHitKeepsBothPresentAndMissingAssets() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        let first = try XCTUnwrap(assets.first)
        let second = try XCTUnwrap(assets.last)
        try fixture.put(first, json: fixture.normal)
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual((result[first] ?? nil)?.data.free, 1000)
        XCTAssertTrue(result.keys.contains(second))
        XCTAssertNil(result[second] ?? nil)
    }

    func testUnknownBulkAssetTypeCompletesWithUnavailableValue() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [nil]).first)
        try fixture.put(asset, json: fixture.normal)
        let result = fetch(fixture, assets: [asset])
        XCTAssertTrue(result.keys.contains(asset))
        XCTAssertNil(result[asset] ?? nil)
    }

    func testBulkEquilibriumMapsEachCurrencyInsteadOfReusingFirstBalance() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.equilibrium, .equilibrium])
        for asset in assets { try fixture.put(asset, json: fixture.equilibrium) }
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual((result[assets[0]] ?? nil)?.data.free, 1000)
        XCTAssertEqual((result[assets[1]] ?? nil)?.data.free, 2000)
    }

    func testBulkEthereumJSONMappingWorksWithoutSubstrateRuntime() throws {
        let fixture = try AccountFetchingFixture()
        fixture.registry.hasRuntime = false
        let assets = AccountFetchingFixture.assets(types: [nil, nil], ethereum: true)
        for asset in assets { try fixture.put(asset, json: fixture.normal) }
        let result = fetch(fixture, assets: assets)
        for asset in assets { XCTAssertEqual((result[asset] ?? nil)?.data.free, 1000) }
    }

    func testBulkMissingRuntimeStillReportsEveryRequestedCachedAsset() throws {
        let fixture = try AccountFetchingFixture()
        fixture.registry.hasRuntime = false
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset, .assets, .equilibrium])
        for asset in assets { try fixture.put(asset, json: fixture.normal) }
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual(Set(result.keys), Set(assets))
        for asset in assets { XCTAssertNil(result[asset] ?? nil) }
    }

    func testDuplicateRequestedAssetsDoNotCrashOrDuplicateResults() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        try fixture.put(asset, json: fixture.normal)
        let result = fetch(fixture, assets: [asset, asset])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual((result[asset] ?? nil)?.data.free, 1000)
    }

    func testAsyncSingleFetchUsesTheSameBalanceMapping() async throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        try fixture.put(asset, json: fixture.normal)
        let result = await fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset))
        XCTAssertEqual(result.0, asset)
        XCTAssertEqual(result.1?.data.free, 1000)
    }

    func testAsyncUniqueKeyFetchIncludesOnlyRequestedAccountAndAssetKeys() async throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        try fixture.put(assets[0], json: fixture.normal)
        try fixture.put(assets[1], json: fixture.orml)
        let result = try await fixture.service.fetchByUniqKey(for: assets, wallet: fixture.wallet)
        let keys = try assets.map { $0.uniqueKey(accountId: try fixture.account(for: $0)) }
        XCTAssertEqual(Set(result.keys), Set(keys))
        for key in keys { XCTAssertEqual((result[key] ?? nil)?.data.free, 1000) }
    }

    func testBulkAssetsAndSoraMappingsRetainTheirBalances() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.soraAsset, .soraAsset, .assets], sora: true)
        try fixture.put(assets[0], json: fixture.normal)
        try fixture.put(assets[1], json: fixture.orml)
        try fixture.put(assets[2], json: fixture.assetAccount)
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual((result[assets[0]] ?? nil)?.nonce, 3)
        XCTAssertEqual((result[assets[1]] ?? nil)?.data.frozen, 40)
        XCTAssertEqual((result[assets[2]] ?? nil)?.data.free, 1000)
    }

    func testBulkNullPayloadsKeepAllAssetIdentities() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset, .assets, .equilibrium])
        for asset in assets { try fixture.put(asset, json: NSNull()) }
        let result = fetch(fixture, assets: assets)
        XCTAssertEqual(Set(result.keys), Set(assets))
        for asset in assets { XCTAssertNil(result[asset] ?? nil) }
    }

    func testAsyncBulkRepositoryFailureCompletesWithoutLeakingContinuation() async throws {
        let fixture = try AccountFetchingFixture()
        fixture.repository.failure = fixture.error
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        let result = await fixture.service.fetch(for: assets, wallet: fixture.wallet)
        XCTAssertTrue(result.isEmpty)
    }

    func testAsyncUnsupportedAssetCompletesWithItsOriginalIdentity() async throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [nil]).first)
        try fixture.put(asset, json: fixture.normal)
        let result = await fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset))
        XCTAssertEqual(result.0, asset)
        XCTAssertNil(result.1)
    }

    func testAsyncEquilibriumFetchReturnsOnlyTheRequestedCurrency() async throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.equilibrium, .equilibrium])
        let asset = try XCTUnwrap(assets.last)
        try fixture.put(asset, json: fixture.equilibrium)
        let result = await fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset))
        XCTAssertEqual(result.0, asset)
        XCTAssertEqual(result.1?.data.free, 2000)
    }

    private func fetch(_ fixture: AccountFetchingFixture, assets: [ChainAsset]) -> [ChainAsset: AccountInfo?] {
        let done = expectation(description: "batch account mapping")
        var received: [ChainAsset: AccountInfo?] = [:]
        fixture.service.fetch(for: assets, wallet: fixture.wallet) { result in
            received = result
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        return received
    }
}
