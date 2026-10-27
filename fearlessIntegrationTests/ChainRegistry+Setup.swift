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

        _ = IntegrationRegistryReadiness.wait(
            timeout: timeout,
            isReady: {
                guard let requiredChainId = requiredChainId else {
                    return !chainRegistry.availableChains.isEmpty
                }
                return chainRegistry.getChain(for: requiredChainId) != nil &&
                    chainRegistry.getConnection(for: requiredChainId) != nil &&
                    chainRegistry.getRuntimeProvider(for: requiredChainId) != nil
            },
            start: { chainRegistry.performColdBoot() }
        )

        // Callers retain their explicit skip/error if required services time out.
        return chainRegistry
    }
}

enum IntegrationRegistryReadiness {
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
}
