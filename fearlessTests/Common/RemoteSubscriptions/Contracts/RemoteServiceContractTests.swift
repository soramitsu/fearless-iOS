import Foundation
import RobinHood
import XCTest
import SSFUtils
@testable import fearless

@MainActor
final class RemoteServiceContractTests: XCTestCase {
    func testPendingAttachSharesOneRemoteSubscriptionAndDeliversBothPublicCompletions() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        fixture.runtime.holdNext = true
        let first = RemoteContractCompletion()
        let second = RemoteContractCompletion()
        let service = try XCTUnwrap(fixture.service)
        let one = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "shared",
            queue: .main,
            closure: first.receive
        )
        let two = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "shared",
            queue: .main,
            closure: second.receive
        )
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(fixture.runtime.fetchCount, 1)
        fixture.runtime.releaseGates()
        await fulfillment(of: [first.received, second.received], timeout: 3)
        XCTAssertEqual(first.outcomes, ["success"])
        XCTAssertEqual(second.outcomes, ["success"])
        XCTAssertEqual(first.deliveredOnMain, [true])
        XCTAssertEqual(fixture.engine.requests.count, 1)
        let key = try RemoteContractMetadata.remote(.totalIssuance).toHex(includePrefix: true)
        try await fixture.performBatch(in: self) { try fixture.engine.emit([[key, "0x08"]], to: fixture.latestId()) }
        XCTAssertEqual(fixture.repository.values, [ChainStorageItem(identifier: "global", data: Data([8]))])
    }

    func testActiveAttachReusesTransportAndFinalDetachReleasesItsRemoteSubscription() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        let service = try XCTUnwrap(fixture.service)
        let first = RemoteContractCompletion()
        let one = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "shared",
            queue: .main,
            closure: first.receive
        )
        await fulfillment(of: [first.received], timeout: 3)
        let second = RemoteContractCompletion()
        let two = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "shared",
            queue: .main,
            closure: second.receive
        )
        await fulfillment(of: [second.received], timeout: 3)
        XCTAssertEqual(fixture.runtime.fetchCount, 1)
        let firstDetached = RemoteContractCompletion()
        service.detachFromSubscription("shared", subscriptionId: one, queue: .main, closure: firstDetached.receive)
        await fulfillment(of: [firstDetached.received], timeout: 3)
        XCTAssertEqual(fixture.engine.activeIds.count, 1)
        let cancelled = expectation(description: "Final owner released the real storage container")
        fixture.engine.onCancel = { cancelled.fulfill() }
        let lastDetached = RemoteContractCompletion()
        service.detachFromSubscription("shared", subscriptionId: two, queue: .main, closure: lastDetached.receive)
        await fulfillment(of: [lastDetached.received, cancelled], timeout: 3)
        fixture.engine.onCancel = nil
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
    }

    func testDetachingLastPendingOwnerCancelsEncodingAndDoesNotPublishLateSuccess() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        fixture.runtime.holdNext = true
        let service = try XCTUnwrap(fixture.service)
        let attached = RemoteContractCompletion()
        let identifier = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "pending",
            queue: .main,
            closure: attached.receive
        )
        let batch = try XCTUnwrap(fixture.queue.batches.last)
        let detached = RemoteContractCompletion()
        service.detachFromSubscription("pending", subscriptionId: identifier, queue: .main, closure: detached.receive)
        await fulfillment(of: [detached.received], timeout: 3)
        fixture.runtime.releaseGates()
        await fulfillment(of: [batch.finished], timeout: 3)
        XCTAssertEqual(detached.outcomes, ["success"])
        XCTAssertTrue(attached.outcomes.isEmpty)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
    }

    func testDetachingOnePendingOwnerPreservesTheOtherOwnersCompletion() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        fixture.runtime.holdNext = true
        let service = try XCTUnwrap(fixture.service)
        let removed = RemoteContractCompletion()
        let retained = RemoteContractCompletion()
        let first = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "pending",
            queue: .main,
            closure: removed.receive
        )
        _ = service.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "pending",
            queue: .main,
            closure: retained.receive
        )
        let detached = RemoteContractCompletion()
        service.detachFromSubscription("pending", subscriptionId: first, queue: .main, closure: detached.receive)
        await fulfillment(of: [detached.received], timeout: 3)
        fixture.runtime.releaseGates()
        await fulfillment(of: [retained.received], timeout: 3)
        XCTAssertTrue(removed.outcomes.isEmpty)
        XCTAssertEqual(retained.outcomes, ["success"])
        XCTAssertEqual(fixture.engine.requests.count, 1)
    }

    func testRuntimeFailureCompletesThePublicAttachWithFailureInsteadOfHanging() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.runtime.failure = RemoteContractError.runtime
        fixture.makeService()
        let completion = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "failure",
            queue: .main,
            closure: completion.receive
        )
        await fulfillment(of: [completion.received], timeout: 3)
        XCTAssertEqual(completion.outcomes, ["failure"])
        XCTAssertTrue(fixture.engine.requests.isEmpty)
    }

    func testFailedInitializationClearsPendingStateSoTheSameCacheKeyCanRetry() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.runtime.failure = RemoteContractError.runtime
        fixture.makeService()
        // The service handles a result on another queue after the operation's completion block has returned.
        let logged = expectation(description: "The failure was handled")
        fixture.logger.onError = { logged.fulfill() }
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "retry",
            queue: nil,
            closure: nil
        )
        let batch = try XCTUnwrap(fixture.queue.batches.last)
        await fulfillment(of: [batch.finished, logged], timeout: 3)
        XCTAssertFalse(fixture.logger.errors.isEmpty)
        fixture.runtime.failure = nil
        let retried = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "retry",
            queue: .main,
            closure: retried.receive
        )
        XCTAssertEqual(fixture.runtime.fetchCount, 2)
        if fixture.runtime.fetchCount == 2 {
            await fulfillment(of: [retried.received], timeout: 3)
            XCTAssertEqual(retried.outcomes, ["success"])
        }
    }

    func testTransportSubscribeFailureIsNotReportedAsSuccessfulAttachment() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.engine.subscribeError = RemoteContractError.subscription
        fixture.makeService()
        let completion = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()],
            chainId: fixture.asset.chain.chainId,
            cacheKey: "transport",
            queue: .main,
            closure: completion.receive
        )
        await fulfillment(of: [completion.received], timeout: 3)
        XCTAssertEqual(completion.outcomes, ["failure"])
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
    }

    func testDetachUnknownSubscriptionAcknowledgesWithoutStartingNetworkWork() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        let completion = RemoteContractCompletion()
        fixture.service?.detachFromSubscription(
            "unknown",
            subscriptionId: UUID(),
            queue: .main,
            closure: completion.receive
        )
        await fulfillment(of: [completion.received], timeout: 3)
        XCTAssertEqual(completion.outcomes, ["success"])
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        XCTAssertEqual(fixture.runtime.fetchCount, 0)
    }

    func testLateDetachedInitializationCannotCompleteAReplacementForTheSameCacheKey() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.makeService()
        let service = try XCTUnwrap(fixture.service)
        let first = RemoteContractCompletion()
        let firstGate = fixture.queue.holdNextCompletion()
        defer { firstGate.release() }
        let firstId = service.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "replacement", queue: .main, closure: first.receive
        )
        let firstBatch = try XCTUnwrap(fixture.queue.batches.last)
        await fulfillment(of: [firstGate.reached], timeout: 3)
        let originalRemoteId = try fixture.latestId()
        let engine = fixture.engine
        let originalCancelled = expectation(description: "Original container released its remote subscription")
        engine.onCancel = {
            if engine.cancellations.contains(originalRemoteId) { originalCancelled.fulfill() }
        }
        defer { engine.onCancel = nil }
        let detached = RemoteContractCompletion()
        service.detachFromSubscription(
            "replacement", subscriptionId: firstId, queue: .main, closure: detached.receive
        )
        await fulfillment(of: [detached.received], timeout: 3)
        let replacement = RemoteContractCompletion()
        let replacementGate = fixture.queue.holdNextCompletion()
        defer { replacementGate.release() }
        _ = service.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "replacement", queue: .main, closure: replacement.receive
        )
        let replacementBatch = try XCTUnwrap(fixture.queue.batches.last)
        await fulfillment(of: [replacementGate.reached], timeout: 3)
        let replacementRemoteId = try fixture.latestId()
        firstGate.release()
        await fulfillment(of: [firstBatch.finished, originalCancelled], timeout: 3)
        XCTAssertTrue(first.outcomes.isEmpty)
        XCTAssertTrue(replacement.outcomes.isEmpty)
        replacementGate.release()
        await fulfillment(of: [replacement.received, replacementBatch.finished], timeout: 3)
        XCTAssertEqual(replacement.outcomes, ["success"])
        XCTAssertEqual(fixture.runtime.fetchCount, 2)
        XCTAssertEqual(fixture.engine.requests.count, 2)
        XCTAssertEqual(fixture.engine.activeIds, [replacementRemoteId])
    }

    func testTransportFailureRetiresTheCacheKeyBeforeARecoveryAttach() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.engine.subscribeError = RemoteContractError.subscription
        fixture.makeService()
        let first = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "transport-retry", queue: .main, closure: first.receive
        )
        await fulfillment(of: [first.received], timeout: 3)
        XCTAssertEqual(first.outcomes, ["failure"])
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
        fixture.engine.subscribeError = nil
        let recovered = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "transport-retry", queue: .main, closure: recovered.receive
        )
        await fulfillment(of: [recovered.received], timeout: 3)
        XCTAssertEqual(recovered.outcomes, ["success"])
        XCTAssertEqual(fixture.runtime.fetchCount, 2)
        XCTAssertEqual(fixture.engine.activeIds.count, 1)
    }

    func testMissingRuntimeFailsOnceAndCanRetryAfterRuntimeAppears() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.registry.hasRuntime = false
        fixture.makeService()
        let first = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "runtime-absent", queue: .main, closure: first.receive
        )
        await fulfillment(of: [first.received], timeout: 3)
        XCTAssertEqual(first.outcomes, ["failure"])
        XCTAssertEqual(fixture.runtime.fetchCount, 0)
        fixture.registry.hasRuntime = true
        let recovered = RemoteContractCompletion()
        _ = fixture.service?.attachToSubscription(
            with: [fixture.request()], chainId: fixture.asset.chain.chainId,
            cacheKey: "runtime-absent", queue: .main, closure: recovered.receive
        )
        await fulfillment(of: [recovered.received], timeout: 3)
        XCTAssertEqual(recovered.outcomes, ["success"])
        XCTAssertEqual(fixture.runtime.fetchCount, 1)
    }
}
