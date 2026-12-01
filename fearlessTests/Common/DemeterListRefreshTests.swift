@testable import fearless
import UIKit
import XCTest

@MainActor
final class DemeterListRefreshTests: XCTestCase {
    override func tearDown() { ExactAssetPriceCache.shared.clear(); super.tearDown() }

    func testRefreshStartsANewSnapshotRequest() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: []), test: self)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        XCTAssertTrue(try fixture.activity().isAnimating)
        await fixture.finish(1, snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        XCTAssertEqual(try fixture.content(section: 1).text, "Farm POOL → REWARD")
    }

    func testOlderSuccessCannotReplaceTheLatestSnapshot() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        await fixture.finish(
            1,
            snapshot: fixture.snapshot(pools: [fixture.display.pool(farm: false)]),
            test: self
        )
        await fixture.finish(0, snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        XCTAssertEqual(try fixture.content(section: 1).text, "Stake POOL → REWARD")
    }

    func testOlderFailureCannotPresentAnErrorAfterLatestSuccess() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        await fixture.finish(1, snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        await fixture.fail(0, test: self)
        XCTAssertNil(fixture.controller.presentedViewController)
        XCTAssertEqual(try fixture.content(section: 1).text, "Farm POOL → REWARD")
    }

    func testOlderSuccessKeepsLatestRequestLoading() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        await fixture.finish(0, snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        XCTAssertTrue(try fixture.activity().isAnimating)
        XCTAssertTrue(try fixture.table().refreshControl?.isRefreshing ?? false)
        await fixture.finish(1, snapshot: fixture.snapshot(pools: []), test: self)
        XCTAssertFalse(try fixture.activity().isAnimating)
    }

    func testOlderFailureKeepsLatestRequestLoadingWithoutAnAlert() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        await fixture.fail(0, test: self)
        XCTAssertTrue(try fixture.activity().isAnimating)
        XCTAssertNil(fixture.controller.presentedViewController)
        await fixture.finish(1, snapshot: fixture.snapshot(pools: []), test: self)
    }

    func testCurrentFailureStopsLoadingAndShowsError() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.fail(test: self)
        XCTAssertFalse(try fixture.activity().isAnimating)
        let alert = try XCTUnwrap(fixture.controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, "Demeter unavailable")
    }

    func testFailedRefreshKeepsTheLastSuccessfulPoolSnapshot() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        try fixture.refresh()
        await fixture.provider.waitForRequests(2)
        await fixture.fail(1, test: self)
        XCTAssertEqual(try fixture.content(section: 1).text, "Farm POOL → REWARD")
        XCTAssertFalse(try fixture.activity().isAnimating)
    }

    func testUnknownSectionDoesNotOpenTheFirstPool() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        fixture.controller.tableView(try fixture.table(), didSelectRowAt: IndexPath(row: 0, section: 99))
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }

    func testPendingSnapshotDoesNotRetainTheClosedScreen() async {
        let display = DemeterDisplayFixture()
        let provider = DemeterListProvider()
        var controller: DemeterFarmingViewController? = DemeterFarmingViewController(
            wallet: display.wallet, chain: display.chain, service: provider
        )
        weak var released = controller
        controller?.loadViewIfNeeded()
        await provider.waitForRequests(1)
        controller = nil
        XCTAssertNil(released)
        await provider.complete(0, with: .success(DemeterSnapshot(
            pools: [], rewardTokens: [:], positions: [], capabilities: display.capabilities
        )))
    }

    func testSelectingNoPositionPlaceholderDoesNotOpenTheFirstPool() async throws {
        let fixture = try DemeterListFixture()
        await fixture.provider.waitForRequests(1)
        await fixture.finish(snapshot: fixture.snapshot(pools: [fixture.display.pool()]), test: self)
        fixture.controller.tableView(try fixture.table(), didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }
}
