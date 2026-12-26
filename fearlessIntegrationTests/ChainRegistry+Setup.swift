import Foundation
import SSFModels
@testable import fearless
import XCTest

extension ChainRegistryFacade {
    static func skipUnlessLiveIntegrationEnabled() throws {
        guard ProcessInfo.processInfo.environment["FEARLESS_RUN_LIVE_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("Set FEARLESS_RUN_LIVE_INTEGRATION_TESTS=1 to run live chain-registry integration tests")
        }
    }

    static func setupForIntegrationTest(
        with storageFacade: StorageFacadeProtocol,
        requiredChainId: ChainModel.Id? = nil
    ) -> ChainRegistryProtocol {
        _ = storageFacade
        let chainRegistry = sharedRegistry
        let timeout = IntegrationRegistryReadiness.timeout(
            ProcessInfo.processInfo.environment["FEARLESS_INTEGRATION_SETUP_TIMEOUT_SECONDS"]
        )

        let ready = IntegrationRegistryReadiness.wait(
            timeout: timeout,
            isReady: {
                guard let requiredChainId = requiredChainId else {
                    return !chainRegistry.availableChains.isEmpty
                }
                return IntegrationRegistryReadiness.isReady(
                    for: requiredChainId,
                    hasChain: { chainRegistry.getChain(for: $0) != nil },
                    hasConnection: { chainRegistry.getConnection(for: $0) != nil },
                    hasRuntimeSnapshot: {
                        (chainRegistry.getRuntimeProvider(for: $0) as? RuntimeProvider)?.runtimeSnapshot != nil
                    }
                )
            },
            start: { chainRegistry.performColdBoot() }
        )

        XCTAssertTrue(ready, "Required integration chain and relay runtime snapshots did not become ready within \(timeout)s")
        return chainRegistry
    }
}

enum IntegrationRegistryReadiness {
    static func isReady(
        for chainId: ChainModel.Id,
        hasChain: (ChainModel.Id) -> Bool,
        hasConnection: (ChainModel.Id) -> Bool,
        hasRuntimeSnapshot: (ChainModel.Id) -> Bool
    ) -> Bool {
        let requiredChainIds = [chainId] + (AssetHubStakingRoute.staking(on: chainId).map { [$0.relayChainId] } ?? [])
        return requiredChainIds.allSatisfy {
            hasChain($0) && hasConnection($0) && hasRuntimeSnapshot($0)
        }
    }

    static func timeout(_ rawValue: String?) -> TimeInterval {
        guard let rawValue = rawValue,
              let value = TimeInterval(rawValue), value.isFinite else {
            return 30
        }
        return min(max(value, 0), 300)
    }

    static func wait(
        timeout: TimeInterval,
        isReady: () -> Bool,
        start: () -> Void
    ) -> Bool {
        guard !isReady() else { return true }
        start()
        let boundedTimeout = timeout.isFinite ? min(max(timeout, 0), 300) : 30
        let deadline = Date().addingTimeInterval(boundedTimeout)
        while !isReady(), Date() < deadline {
            RunLoop.current.run(until: min(Date().addingTimeInterval(0.01), deadline))
        }
        return isReady()
    }
}

final class IntegrationRegistryReadinessTests: XCTestCase {
    func testAlreadyReadyDoesNotRestartRegistry() {
        var starts = 0
        XCTAssertTrue(IntegrationRegistryReadiness.wait(timeout: 0, isReady: { true }, start: { starts += 1 }))
        XCTAssertEqual(starts, 0)
    }

    func testUnrelatedChainDoesNotEndWaitBeforeRequiredServicesArrive() {
        final class State {
            var chains: Set<String> = ["bitcoin:mainnet"]
            var hasConnection = false
            var hasRuntime = false
            var starts = 0
        }
        let state = State()
        let chainTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
            state.chains.insert("required-substrate-chain")
            state.hasConnection = true
        }
        let runtimeTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: false) { _ in
            state.hasRuntime = true
        }
        defer {
            chainTimer.invalidate()
            runtimeTimer.invalidate()
        }
        let ready = IntegrationRegistryReadiness.wait(
            timeout: 1,
            isReady: {
                state.chains.contains("required-substrate-chain") && state.hasConnection && state.hasRuntime
            },
            start: { state.starts += 1 }
        )
        XCTAssertTrue(ready)
        XCTAssertTrue(state.hasRuntime)
        XCTAssertEqual(state.starts, 1)
    }

    func testUnavailableRequiredServicesReturnFalseAtTimeout() {
        var starts = 0
        XCTAssertFalse(IntegrationRegistryReadiness.wait(timeout: 0, isReady: { false }, start: { starts += 1 }))
        XCTAssertEqual(starts, 1)
    }

    func testMalformedAndNonfiniteTimeoutsUseBoundedDefault() {
        for value in [nil, "", "bad", "nan", "inf", "-inf"] as [String?] {
            XCTAssertEqual(IntegrationRegistryReadiness.timeout(value), 30)
        }
    }

    func testNegativeTimeoutIsClampedToZero() {
        XCTAssertEqual(IntegrationRegistryReadiness.timeout("-1"), 0)
    }

    func testOversizedTimeoutIsClampedToMaximum() {
        XCTAssertEqual(IntegrationRegistryReadiness.timeout("10000"), 300)
    }

    func testExistingProviderDoesNotEndWaitBeforeRequiredRuntimeSnapshot() {
        final class State {
            var hasSnapshot = false
            var starts = 0
        }
        let state = State()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
            state.hasSnapshot = true
        }
        defer { timer.invalidate() }

        let ready = IntegrationRegistryReadiness.wait(
            timeout: 1,
            isReady: {
                IntegrationRegistryReadiness.isReady(
                    for: Chain.kusama.genesisHash,
                    hasChain: { _ in true },
                    hasConnection: { _ in true },
                    hasRuntimeSnapshot: { _ in state.hasSnapshot }
                )
            },
            start: { state.starts += 1 }
        )

        XCTAssertTrue(ready)
        XCTAssertTrue(state.hasSnapshot)
        XCTAssertEqual(state.starts, 1)
    }

    func testAssetHubSnapshotDoesNotEndWaitBeforeRelaySnapshot() throws {
        let route = try XCTUnwrap(AssetHubStakingRoute.migrating(Chain.kusama.genesisHash))
        final class State {
            var snapshots: Set<String> = []
            var starts = 0
        }
        let state = State()
        state.snapshots.insert(route.stakingChainId)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
            state.snapshots.insert(route.relayChainId)
        }
        defer { timer.invalidate() }

        let ready = IntegrationRegistryReadiness.wait(
            timeout: 1,
            isReady: {
                IntegrationRegistryReadiness.isReady(
                    for: route.stakingChainId,
                    hasChain: { _ in true },
                    hasConnection: { _ in true },
                    hasRuntimeSnapshot: { state.snapshots.contains($0) }
                )
            },
            start: { state.starts += 1 }
        )

        XCTAssertTrue(ready)
        XCTAssertTrue(state.snapshots.contains(route.relayChainId))
        XCTAssertEqual(state.starts, 1)
    }

    func testUnavailableRelaySnapshotReturnsFalseAtBoundedTimeout() throws {
        let route = try XCTUnwrap(AssetHubStakingRoute.migrating(Chain.kusama.genesisHash))
        var starts = 0
        let ready = IntegrationRegistryReadiness.wait(
            timeout: 0,
            isReady: {
                IntegrationRegistryReadiness.isReady(
                    for: route.stakingChainId,
                    hasChain: { _ in true },
                    hasConnection: { _ in true },
                    hasRuntimeSnapshot: { $0 == route.stakingChainId }
                )
            },
            start: { starts += 1 }
        )

        XCTAssertFalse(ready)
        XCTAssertEqual(starts, 1)
    }

    func testRelayMortalityReadinessDoesNotRequireAssetHubSnapshot() {
        var observedSnapshotChains: [String] = []
        let ready = IntegrationRegistryReadiness.isReady(
            for: Chain.kusama.genesisHash,
            hasChain: { _ in true },
            hasConnection: { _ in true },
            hasRuntimeSnapshot: {
                observedSnapshotChains.append($0)
                return true
            }
        )

        XCTAssertTrue(ready)
        XCTAssertEqual(observedSnapshotChains, [Chain.kusama.genesisHash])
    }
}
