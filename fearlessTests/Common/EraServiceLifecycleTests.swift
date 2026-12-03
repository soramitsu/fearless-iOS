@testable import fearless
import RobinHood
import XCTest

final class EraServiceLifecycleTests: XCTestCase {
    func testSetupSubscribesToChainQualifiedActiveEraStorage() throws {
        let fixture = try EraServiceFixture()
        fixture.service.setup()
        fixture.drain()
        let key = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: fixture.chain.chainId)
        XCTAssertEqual(fixture.provider.storageKeys, [key])
    }

    func testRepeatedSetupKeepsOneActiveSubscription() throws {
        let fixture = try EraServiceFixture()
        fixture.service.setup()
        fixture.service.setup()
        fixture.drain()
        XCTAssertEqual(fixture.provider.storageKeys.count, 1)
    }

    func testThrottleAllowsSetupToRestoreSubscription() throws {
        let fixture = try EraServiceFixture()
        fixture.service.setup()
        fixture.service.throttle()
        fixture.service.setup()
        fixture.drain()
        XCTAssertEqual(fixture.provider.storageKeys.count, 2)
    }

    func testEachStopAndRestartCycleCreatesExactlyOneSubscription() throws {
        let fixture = try EraServiceFixture()
        for _ in 0 ..< 3 {
            fixture.service.setup()
            fixture.service.setup()
            fixture.service.throttle()
            fixture.service.throttle()
        }
        fixture.drain()
        XCTAssertEqual(fixture.provider.storageKeys.count, 3)
    }

    func testThrottleBeforeSetupDoesNotCreateASubscription() throws {
        let fixture = try EraServiceFixture()
        fixture.service.throttle()
        fixture.drain()
        XCTAssertTrue(fixture.provider.storageKeys.isEmpty)
        fixture.service.setup()
        fixture.drain()
        XCTAssertEqual(fixture.provider.storageKeys.count, 1)
    }

    func testActiveEraTracksTheLatestReceivedIndex() throws {
        let fixture = try EraServiceFixture()
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveActiveEra(3)
            fixture.service.didReceiveActiveEra(4)
        }
        XCTAssertEqual(fixture.service.activeEra, 4)
    }

    func testFetchOperationDeliversAnEmptyValidatorSnapshot() throws {
        let fixture = try EraServiceFixture()
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
        }
        let snapshot = try fetch(fixture)
        XCTAssertEqual(snapshot.activeEra, 7)
        XCTAssertTrue(snapshot.validators.isEmpty)
    }

    func testNewSnapshotReplacesThePreviousCachedEra() throws {
        let fixture = try EraServiceFixture()
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
        }
        XCTAssertEqual(try fetch(fixture).activeEra, 7)
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 8, validators: []))
        }
        XCTAssertEqual(try fetch(fixture).activeEra, 8)
    }

    func testMissingSnapshotTimesOutInsteadOfLeavingFetchOperationExecuting() throws {
        let fixture = try EraServiceFixture(requestTimeout: 0.02)
        XCTAssertThrowsError(try fetch(fixture)) { error in
            guard case EraValidatorServiceError.requestTimedOut = error else { return XCTFail("Unexpected \(error)") }
        }
    }

    func testFailureInvalidatesCachedSnapshotAndRecoveryDeliversNewEra() throws {
        let fixture = try EraServiceFixture()
        let error = NSError(domain: "era-runtime", code: 42)
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
            fixture.service.didFail(error)
        }
        XCTAssertThrowsError(try fetch(fixture)) { XCTAssertEqual($0 as NSError, error) }
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveActiveEra(8)
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 8, validators: []))
        }
        XCTAssertEqual(try fetch(fixture).activeEra, 8)
    }

    func testThrottleRejectsCachedSnapshotUntilRestartAndFreshDelivery() throws {
        let fixture = try EraServiceFixture()
        fixture.service.setup()
        fixture.drain()
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
        }
        fixture.service.throttle()
        fixture.drain()
        for _ in 0 ..< 2 {
            XCTAssertThrowsError(try fetch(fixture))
        }
        fixture.service.setup()
        fixture.drain()
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 8, validators: []))
        }
        XCTAssertEqual(try fetch(fixture).activeEra, 8)
    }

    func testDrainAcknowledgesInitialStorageCallbackBeforeFreshSnapshot() throws {
        let publication = DispatchQueue(label: "test.era.initial-publication")
        let fixture = try EraServiceFixture(storageObservationQueue: publication)
        publication.suspend()
        fixture.service.setup()
        let beforePublication = fixture.drain(until: .now())
        publication.resume()
        XCTAssertEqual(beforePublication, .timedOut)

        fixture.drain()
        XCTAssertEqual(fixture.provider.waitForInitialDelivery(until: .now()), .success)
        XCTAssertThrowsError(try fetch(fixture)) { error in
            guard case ChainRegistryError.runtimeMetadaUnavailable = error else {
                return XCTFail("Unexpected \(error)")
            }
        }
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 8, validators: []))
        }
        XCTAssertEqual(try fetch(fixture).activeEra, 8)
    }

    private func fetch(_ fixture: EraServiceFixture) throws -> EraStakersInfo {
        let operation = fixture.service.fetchInfoOperation()
        let done = expectation(description: "snapshot operation completes")
        operation.completionBlock = { done.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        wait(for: [done], timeout: 1)
        return try XCTUnwrap(operation.result).get()
    }
}
