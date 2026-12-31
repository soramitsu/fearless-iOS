@testable import fearless
import UIKit
import XCTest

@MainActor
final class DemeterListScreenTests: XCTestCase {
    override func tearDown() { ExactAssetPriceCache.shared.clear(); super.tearDown() }

    func testInitialLoadStartsOneRequestAndDisplaysLoading() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        XCTAssertTrue(try fixture.activity().isAnimating)
        XCTAssertTrue(try fixture.table().window === fixture.window)
        XCTAssertNotNil(fixture.window.windowScene)
        XCTAssertEqual(fixture.controller.title, "Demeter Farming")
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
    }

    func testSuccessfulLoadStopsActivityAndRefresh() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
        XCTAssertFalse(try fixture.activity().isAnimating)
        XCTAssertFalse(try fixture.table().refreshControl?.isRefreshing ?? true)
    }

    func testEmptySnapshotKeepsBothInformativePlaceholderRows() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
        let table = try fixture.table()
        XCTAssertEqual(fixture.controller.numberOfSections(in: table), 2)
        XCTAssertEqual(fixture.controller.tableView(table, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(fixture.controller.tableView(table, numberOfRowsInSection: 1), 1)
        XCTAssertEqual(try fixture.content(section: 0).text, "No active Demeter positions")
        XCTAssertEqual(try fixture.content(section: 1).text, "No Demeter pools")
    }

    func testHeadersDescribePositionsAndPools() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
        let table = try fixture.table()
        XCTAssertEqual(fixture.controller.tableView(table, titleForHeaderInSection: 0), "Your positions")
        XCTAssertEqual(fixture.controller.tableView(table, titleForHeaderInSection: 1), "Farms and staking")
    }

    func testPoolCellUsesCanonicalAssetsAndExactValuation() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        let content = try fixture.content(section: 1)
        XCTAssertEqual(content.text, "Farm POOL → REWARD")
        XCTAssertEqual(content.secondaryText, "APR 7884% · TVL $200")
    }

    func testPositionCellUsesIndependentAssetPrecisions() async throws {
        let fixture = try DemeterListFixture()
        let pool = fixture.display.pool()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [pool], positions: [fixture.position(pool)]),
            test: self
        )
        XCTAssertEqual(try fixture.content(section: 0).text, "Farm POOL")
        XCTAssertEqual(try fixture.content(section: 0).secondaryText, "Deposited 1.25 · Rewards 2.5 REWARD")
    }

    func testZeroDepositAndRewardsDoNotCreateAnActivePosition() async throws {
        let fixture = try DemeterListFixture()
        let pool = fixture.display.pool()
        await fixture.provider.waitForRequests(1)
        let position = fixture.position(pool, amount: "0", reward: "0")
        await fixture.finish(snapshot: fixture.snapshot(pools: [pool], positions: [position]), test: self)
        XCTAssertEqual(try fixture.content(section: 0).text, "No active Demeter positions")
    }

    func testClaimableRewardWithoutDepositKeepsPositionVisible() async throws {
        let fixture = try DemeterListFixture()
        let pool = fixture.display.pool()
        await fixture.provider.waitForRequests(1)
        let position = fixture.position(pool, amount: "0", reward: "25000")
        await fixture.finish(snapshot: fixture.snapshot(pools: [pool], positions: [position]), test: self)
        XCTAssertEqual(try fixture.content(section: 0).secondaryText, "Deposited 0 · Rewards 2.5 REWARD")
    }

    func testRemovedPoolWithoutActivePositionIsHidden() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [fixture.display.pool(removed: true)]),
            test: self
        )
        XCTAssertEqual(try fixture.content(section: 1).text, "No Demeter pools")
    }

    func testRemovedPoolWithActivePositionRemainsVisible() async throws {
        let fixture = try DemeterListFixture()
        let pool = fixture.display.pool(removed: true)
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [pool], positions: [fixture.position(pool)]),
            test: self
        )
        XCTAssertEqual(try fixture.content(section: 1).text, "Farm POOL → REWARD")
    }

    func testActivePositionSortsBeforeHigherAPRPool() async throws {
        let fixture = try DemeterListFixture()
        let farm = fixture.display.pool()
        let stake = fixture.display.pool(farm: false)
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [stake, farm], positions: [fixture.position(farm)]),
            test: self
        )
        XCTAssertEqual(try fixture.content(section: 1).text, "Farm POOL → REWARD")
        XCTAssertEqual(try fixture.content(section: 1, row: 1).text, "Stake POOL → REWARD")
    }

    func testPoolsWithoutPositionsSortByDescendingAPR() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [fixture.display.pool(), fixture.display.pool(farm: false)]),
            test: self
        )
        XCTAssertEqual(try fixture.content(section: 1).text, "Stake POOL → REWARD")
        XCTAssertEqual(try fixture.content(section: 1, row: 1).text, "Farm POOL → REWARD")
    }

    func testUnavailablePalletShowsCapabilityReason() async throws {
        let fixture = try DemeterListFixture()
        let capabilities = DemeterRuntimeCapabilities(palletAvailable: false, storage: [], calls: [])
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [], capabilities: capabilities), test: self)
        XCTAssertEqual(try fixture.content(section: 1).text, capabilities.unavailableReason)
    }

    func testMissingPriceUsesNaturalPoolAmount() async throws {
        let fixture = try DemeterListFixture()
        ExactAssetPriceCache.shared.clear()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        XCTAssertEqual(try fixture.content(section: 1).secondaryText, "APR Price unavailable · TVL 100 POOL")
    }

    func testSelectingPoolOpensItsDetailScreen() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        fixture.controller.tableView(try fixture.table(), didSelectRowAt: IndexPath(row: 0, section: 1))
        let detail = try XCTUnwrap(fixture.navigation.topViewController as? DemeterPoolDetailViewController)
        detail.loadViewIfNeeded()
        XCTAssertEqual(detail.title, "Farm POOL")
    }

    func testSelectingPositionOpensItsMatchingPool() async throws {
        let fixture = try DemeterListFixture()
        let pool = fixture.display.pool(farm: false)
        await fixture.provider.waitForRequests(1)
        await fixture.finish(
            snapshot: fixture.snapshot(pools: [pool], positions: [fixture.position(pool)]),
            test: self
        )
        fixture.controller.tableView(try fixture.table(), didSelectRowAt: IndexPath(row: 0, section: 0))
        let detail = try XCTUnwrap(fixture.navigation.topViewController as? DemeterPoolDetailViewController)
        detail.loadViewIfNeeded()
        XCTAssertEqual(detail.title, "Stake POOL")
    }

    func testSelectingEmptyPlaceholderDoesNotNavigate() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
        fixture.controller.tableView(try fixture.table(), didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }
}
