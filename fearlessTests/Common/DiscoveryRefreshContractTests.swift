import SSFModels
import XCTest
@testable import fearless

final class DiscoveryRefreshContractTests: XCTestCase {
    func testCompleteCatalogRefreshesNetworksOutsideRequestedRows() async throws {
        let first = DiscoveryPipelineFixture.asset("first")
        let second = DiscoveryPipelineFixture.asset("second")
        let fixture = DiscoveryPipelineFixture(chains: [first.chain, second.chain])
        _ = await fixture.refresh([first])
        let calls = await fixture.scans.calls
        XCTAssertEqual(try XCTUnwrap(calls.last).chainIds, ["first", "second"])
        XCTAssertEqual(calls.last?.trigger, .pullToRefresh)
    }

    func testDisabledCatalogNetworksRemainEligibleForDiscovery() async {
        let asset = DiscoveryPipelineFixture.asset("disabled", disabled: true)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, ["disabled"])
        XCTAssertTrue(asset.chain.disabled)
    }

    func testDuplicateCatalogRowsScanOnlyOnce() async {
        let asset = DiscoveryPipelineFixture.asset("duplicate")
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain, asset.chain])
        _ = await fixture.refresh([asset, asset])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, ["duplicate"])
    }

    func testUnrequestedTestnetIsExcluded() async {
        let asset = DiscoveryPipelineFixture.asset("testnet", testnet: true)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, [])
        XCTAssertEqual(calls.last?.includeTestnets, false)
    }

    func testOnlyExplicitlyRequestedTestnetJoinsProductionCatalog() async {
        let first = DiscoveryPipelineFixture.asset("requested", testnet: true)
        let second = DiscoveryPipelineFixture.asset("unrequested", testnet: true)
        let production = DiscoveryPipelineFixture.asset("production")
        let fixture = DiscoveryPipelineFixture(chains: [first.chain, second.chain, production.chain])
        _ = await fixture.refresh([first])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, ["requested", "production"])
        XCTAssertEqual(calls.last?.includeTestnets, true)
    }

    func testIncompleteCatalogFallsBackToRequestedRows() async {
        let requested = DiscoveryPipelineFixture.asset("requested")
        let unrelated = DiscoveryPipelineFixture.asset("unrelated")
        let fixture = DiscoveryPipelineFixture(chains: [unrelated.chain], complete: false)
        _ = await fixture.refresh([requested])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, ["requested"])
    }

    func testFailedCatalogStillRefreshesRequestedRows() async {
        let asset = DiscoveryPipelineFixture.asset("requested")
        let fixture = DiscoveryPipelineFixture(chains: [], failure: URLError(.cannotLoadFromNetwork))
        _ = await fixture.refresh([asset])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, ["requested"])
    }

    func testCancelledCatalogDoesNotStartFallbackBalanceScan() async {
        let asset = DiscoveryPipelineFixture.asset("cancelled")
        let fixture = DiscoveryPipelineFixture(chains: [])
        let entered = expectation(description: "catalog read entered")
        await fixture.catalog.waitForCancellation { entered.fulfill() }
        let refresh = Task { await fixture.refresh([asset]) }
        defer { refresh.cancel() }
        await fulfillment(of: [entered], timeout: 2)
        refresh.cancel()
        _ = await refresh.value
        let calls = await fixture.scans.calls
        XCTAssertTrue(calls.isEmpty)
    }

    func testCompleteEmptyCatalogDoesNotFallbackToObsoleteRequestedRows() async {
        let fixture = DiscoveryPipelineFixture(chains: [])
        _ = await fixture.refresh([DiscoveryPipelineFixture.asset("removed")])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.last?.chainIds, [])
    }

    func testRefreshReturnsTheScannedWalletIdentity() async {
        let fixture = DiscoveryPipelineFixture(chains: [])
        let result = await fixture.refresh([])
        XCTAssertEqual(result.metaId, fixture.wallet.metaId)
    }

    func testExplicitWalletReplacementAppliesToLaterRefreshWithoutWalletArgument() async {
        let fixture = DiscoveryPipelineFixture(chains: [])
        let replacement = AccountGenerator.generateMetaAccount()
        _ = await fixture.refresh([], wallet: replacement)
        let result = await fixture.refresh([])
        let calls = await fixture.scans.calls
        XCTAssertEqual(calls.map(\.walletId), [replacement.metaId, replacement.metaId])
        XCTAssertEqual(result.metaId, replacement.metaId)
    }

    func testRankedNativeAssetGetsShownPreferenceAndExactEvent() async {
        let asset = DiscoveryPipelineFixture.asset("ranked", rank: 1)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .shown)
        XCTAssertEqual(fixture.events.notifications, [AssetVisibilityPreferenceChangedEvent(
            walletId: fixture.wallet.metaId, assetKey: asset.assetKey, preference: .shown
        )])
    }

    func testExplicitHideIsPreservedForRankedNativeAsset() async {
        let asset = DiscoveryPipelineFixture.asset("hidden", rank: 1)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain]); fixture.set(.hidden, asset: asset)
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .hidden)
        XCTAssertTrue(fixture.events.notifications.isEmpty)
    }

    func testAlreadyShownAssetDoesNotEmitDuplicatePreferenceChanges() async {
        let asset = DiscoveryPipelineFixture.asset("shown", rank: 1)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain]); fixture.set(.shown, asset: asset)
        _ = await fixture.refresh([asset]); _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .shown)
        XCTAssertTrue(fixture.events.notifications.isEmpty)
    }

    func testPositiveUnrankedAssetRemainsAutomatic() async {
        let asset = DiscoveryPipelineFixture.asset("unranked")
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .auto)
        XCTAssertTrue(fixture.events.notifications.isEmpty)
    }

    func testRankedNonNativeAssetRemainsAutomatic() async {
        let asset = DiscoveryPipelineFixture.asset("token", rank: 1, utility: false)
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .auto)
    }

    func testSoraNexusXorIsShownWithoutRegistryRank() async {
        let asset = DiscoveryPipelineFixture.asset("nexus", name: "SORA Nexus", symbol: "xor")
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .shown)
    }

    func testSoraNexusNonNativeXorCannotAcquireNativePreference() async {
        let asset = DiscoveryPipelineFixture.asset("nexus-token", name: "SORA Nexus", utility: false, symbol: "XOR")
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain])
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .auto)
    }

    func testRefreshMigrationPreservesNewerExplicitShowOverLegacyHide() async {
        let asset = DiscoveryPipelineFixture.asset("legacy")
        let wallet = AccountGenerator.generateMetaAccount().replacingAssetsVisibility([
            AssetVisibility(assetId: asset.asset.symbol, hidden: true)
        ])
        let fixture = DiscoveryPipelineFixture(chains: [asset.chain], wallet: wallet)
        fixture.set(.shown, asset: asset)
        _ = await fixture.refresh([asset])
        XCTAssertEqual(fixture.preference(asset), .shown)
    }
}
