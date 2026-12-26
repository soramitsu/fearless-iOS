import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class WalletDiscoveryLifecycleTests: WalletDiscoveryLifecycleCase {
    func testSetupScansAllProductionNetworksIncludingDisabledRows() async throws {
        let normal = DiscoveryPipelineFixture.asset("normal")
        let disabled = DiscoveryPipelineFixture.asset("disabled", disabled: true)
        let testnet = DiscoveryPipelineFixture.asset("testnet", testnet: true)
        let f = try fixture(chains: [normal.chain, disabled.chain, testnet.chain])
        await f.setup()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(try Set(XCTUnwrap(calls.first).chainIds), ["normal", "disabled"])
        XCTAssertEqual(calls.first?.trigger, .walletCreatedOrImported)
        XCTAssertEqual(calls.first?.walletId, f.wallet.metaId)
        XCTAssertEqual(calls.first?.includeTestnets, false)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: f.initialKey(f.wallet)))
    }

    func testSetupRegistersObserverForRegistryAndEvents() async throws {
        let f = try fixture(chains: [])
        await f.setup()
        let identity = ObjectIdentifier(f.observer)
        XCTAssertEqual(f.registry.subscribed, [identity])
        XCTAssertEqual(f.events.added, [identity])
    }

    func testRepeatedSetupDoesNotDuplicateRegistrations() async throws {
        let f = try fixture(chains: [])
        await f.setup()
        await f.setup()
        XCTAssertEqual(f.registry.subscribed.count, 1)
        XCTAssertEqual(f.events.added.count, 1)
    }

    func testThrottleRemovesBothRegistryAndEventObservers() async throws {
        let f = try fixture(chains: [])
        await f.setup()
        f.observer.throttle()
        let identity = ObjectIdentifier(f.observer)
        XCTAssertEqual(f.registry.unsubscribed, [identity])
        XCTAssertEqual(f.events.removed, [identity])
    }

    func testRepeatedThrottleDoesNotUnregisterTwice() async throws {
        let f = try fixture(chains: [])
        await f.setup()
        f.observer.throttle()
        f.observer.throttle()
        XCTAssertEqual(f.registry.unsubscribed.count, 1)
        XCTAssertEqual(f.events.removed.count, 1)
    }

    func testEmptyInitialCatalogLeavesInitialDiscoveryRetryable() async throws {
        let f = try fixture(chains: [])
        await f.setup()
        let calls = await f.scans.calls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: f.initialKey(f.wallet)))
    }

    func testInitialCatalogFailureCanBeRetriedAfterRestart() async throws {
        let chain = DiscoveryPipelineFixture.asset("recovered").chain
        let f = try fixture(chains: [chain], failure: URLError(.cannotLoadFromNetwork))
        await f.setup()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: f.initialKey(f.wallet)))
        f.observer.throttle()
        await f.catalog.replace(chains: [chain])
        await f.setup()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.trigger, .walletCreatedOrImported)
    }

    func testIncompleteInitialCatalogDoesNotScanOrConsumeInitialMarker() async throws {
        let f = try fixture(chains: [DiscoveryPipelineFixture.asset("partial").chain], complete: false)
        await f.setup()
        let calls = await f.scans.calls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: f.initialKey(f.wallet)))
    }

    func testCompletedInitialDiscoveryUsesBoundedDailySweep() async throws {
        let chains = ["03", "01", "02"].map { DiscoveryPipelineFixture.asset($0).chain }
        let f = try fixture(chains: chains + [DiscoveryPipelineFixture.asset("00", testnet: true).chain], initialComplete: true)
        await f.setup()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.chainIds, ["01", "02"])
        XCTAssertEqual(calls.first?.trigger, .dailySweep)
    }

    func testDailyFailureClearsAttemptSoForegroundCanRetry() async throws {
        let chain = DiscoveryPipelineFixture.asset("daily-retry").chain
        let f = try fixture(chains: [chain], failure: URLError(.cannotLoadFromNetwork), initialComplete: true)
        await f.setup()
        XCTAssertTrue(f.scheduler.isDue(walletId: f.wallet.metaId))
        await f.catalog.replace(chains: [chain])
        await f.foreground()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.trigger, .dailySweep)
    }

    func testRecentDailyAttemptDoesNotScanOnSetupOrForeground() async throws {
        let f = try fixture(chains: [DiscoveryPipelineFixture.asset("not-due").chain], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        await f.foreground()
        let calls = await f.scans.calls
        let requests = await f.catalog.requests
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(requests, 0)
    }

    func testThrottleStopsForegroundDiscovery() async throws {
        let f = try fixture(chains: [DiscoveryPipelineFixture.asset("paused").chain], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        f.observer.throttle()
        f.scheduler.clearAttempt(walletId: f.wallet.metaId)
        await f.foreground()
        let calls = await f.scans.calls
        XCTAssertTrue(calls.isEmpty)
    }
}
