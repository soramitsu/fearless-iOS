import Foundation
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class WebSocketProviderLifecycleTests: XCTestCase {
    func testSubscribesToExactStorageMethodAndHexKey() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        XCTAssertEqual(f.engine.calls.count, 1)
        XCTAssertEqual(f.engine.calls.first?.0, RPCMethod.storageSubscribe)
        XCTAssertEqual(f.engine.calls.first?.1, [["0xaabb"]])
    }

    func testMultipleGeneratedKeysUseOnlyThePrimaryKey() async throws {
        let f = try WebSocketProviderFixture()
        f.make(keys: [f.key, Data([0xCC])])
        await f.start(in: self)
        XCTAssertEqual(f.engine.calls.first?.1, [["0xaabb"]])
    }

    func testEmptyKeyResultPublishesNoKeysFailure() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Empty keys reported")
        f.trigger.onTrigger = { notified.fulfill() }
        f.make(keys: [])
        f.queue.isSuspended = false
        await fulfillment(of: [notified], timeout: 3)
        XCTAssertTrue(f.engine.calls.isEmpty)
        do {
            _ = try await f.value(in: self)
            XCTFail("Missing key must remain a fetch error")
        } catch {
            guard case WebSocketProviderSourceError.noKeysFound = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testThrowingKeyClosurePublishesTheOriginalFailure() async throws {
        let f = try WebSocketProviderFixture()
        f.make(closureError: RemoteContractError.read)
        f.queue.isSuspended = false
        XCTAssertEqual(f.trigger.notifications, 1)
        do {
            _ = try await f.value(in: self)
            XCTFail("Key construction failure must survive")
        } catch {
            guard case RemoteContractError.read = error else { return XCTFail("Wrong error: \(error)") }
        }
        XCTAssertTrue(f.engine.calls.isEmpty)
    }

    func testRuntimeFailurePreventsSubscriptionAndSurvivesFetch() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Runtime failure reported")
        f.trigger.onTrigger = { notified.fulfill() }
        f.runtime.failure = RemoteContractError.runtime
        f.make()
        f.queue.isSuspended = false
        await fulfillment(of: [notified], timeout: 3)
        do {
            _ = try await f.value(in: self)
            XCTFail("Runtime failure must survive")
        } catch {
            guard case RemoteContractError.runtime = error else { return XCTFail("Wrong error: \(error)") }
        }
        XCTAssertTrue(f.engine.calls.isEmpty)
    }

    func testAsynchronousKeyFailureIsReportedWithoutSubscribing() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Key operation failure reported")
        f.trigger.onTrigger = { notified.fulfill() }
        f.make(operationError: RemoteContractError.read)
        f.queue.isSuspended = false
        await fulfillment(of: [notified], timeout: 3)
        XCTAssertTrue(f.engine.calls.isEmpty)
        do {
            _ = try await f.value(in: self)
            XCTFail("Key operation failure must survive")
        } catch {
            guard case RemoteContractError.read = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testDeallocationCancelsTheExactRemoteIdentifier() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        weak var old = f.source
        f.source = nil
        XCTAssertNil(old)
        XCTAssertEqual(f.engine.cancellations, [73])
    }

    func testThrownSubscriptionErrorNotifiesWithoutDeadlocking() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Throwing subscription reports failure")
        f.trigger.onTrigger = { notified.fulfill() }
        f.engine.mode = .throwsError
        f.make()
        f.queue.isSuspended = false
        await fulfillment(of: [f.engine.returned, notified], timeout: 3)
        // Do not enter a second locked API after a failed liveness assertion.
        guard f.trigger.notifications == 1 else { return }
        do {
            _ = try await f.value(in: self)
            XCTFail("Subscription failure must survive")
        } catch {
            guard case RemoteContractError.subscription = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testImmediateSubscriptionFailureCallbackCanComplete() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Inline failure callback reports error")
        f.trigger.onTrigger = { notified.fulfill() }
        f.engine.mode = .immediateFailure
        f.make()
        f.queue.isSuspended = false
        await fulfillment(of: [f.engine.returned, notified], timeout: 3)
        XCTAssertEqual(f.trigger.notifications, 1)
    }

    func testImmediateSubscriptionValueCallbackCanComplete() async throws {
        let f = try WebSocketProviderFixture()
        let notified = expectation(description: "Inline value callback reports data")
        f.trigger.onTrigger = { notified.fulfill() }
        f.engine.mode = .immediateValue
        f.make()
        f.queue.isSuspended = false
        await fulfillment(of: [f.engine.returned, notified], timeout: 3)
        guard f.trigger.notifications == 1 else { return }
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.item, "7")
    }
}
