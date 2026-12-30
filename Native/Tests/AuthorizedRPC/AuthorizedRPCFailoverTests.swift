import Foundation
import Network
import XCTest
@testable import SSFUtils
import Starscream

final class AuthorizedRPCFailoverTests: XCTestCase {
    func testRetryDelegateReplacesURLWithoutDeadlockAndResumesPendingRead() throws {
        let endpoint = try LocalHandshakeEndpoint(test: self)
        defer { endpoint.close() }
        let h = FailoverHarness()
        let rotated = expectation(description: "delegate returned from replacement")
        let cancelled = expectation(description: "pending mutation is not replayed")
        let delegate = FailoverDelegate { engine, state in
            guard case .waitingReconnection = state else { return }
            engine.reconnect(url: endpoint.url)
            rotated.fulfill()
        }
        h.rpc.delegate = delegate
        h.rpc.mutex.lock(); h.rpc.changeState(.connecting(attempt: 7)); h.rpc.mutex.unlock()
        let readID: UInt16 = try h.rpc.callMethod("system_health", params: [String](), options: JSONRPCOptions(),
                                                completion: nil as ((Result<String, Error>) -> Void)?)
        let _: UInt16 = try h.rpc.callMethod("author_submitExtrinsic", params: ["signed-fixture"],
                                            options: JSONRPCOptions(writeAuthorization: FailoverAuthority())) {
            (result: Result<String, Error>) in
            guard case .failure(let error) = result else { return XCTFail("mutation must be cancelled") }
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent)
            cancelled.fulfill()
        }
        // This is the real delegate path that used to recursively acquire the
        // nonrecursive request mutex when the retry threshold rotated the URL.
        h.rpc.didReceive(event: .disconnected("fixture outage", 0), client: h.socket)
        wait(for: [rotated, cancelled, endpoint.handshakeReceived], timeout: 3)
        h.rpc.mutex.lock()
        XCTAssertEqual(h.rpc.url, endpoint.url)
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [readID])
        XCTAssertTrue(h.rpc.inProgressRequests.isEmpty)
        if case .connecting = h.rpc.state {} else { XCTFail("new endpoint must finish its handshake") }
        h.rpc.mutex.unlock()
        // No future RPC was needed to open and handshake the replacement TCP
        // connection. The server deliberately does not accept the upgrade.
    }

    func testDormantURLReplacementWaitsForExplicitConnect() throws {
        let endpoint = try LocalHandshakeEndpoint(test: self)
        defer { endpoint.close() }
        let h = FailoverHarness()
        h.rpc.reconnect(url: endpoint.url)
        h.rpc.mutex.lock()
        if case .notConnected = h.rpc.state {} else { XCTFail("dormant engine started unexpectedly") }
        h.rpc.mutex.unlock()
        h.rpc.connectIfNeeded()
        wait(for: [endpoint.handshakeReceived], timeout: 3)
    }

    func testStateDelegateCanEnqueueRequestWithoutRecursiveMutex() {
        let h = FailoverHarness()
        let called = expectation(description: "delegate queued read")
        let delegate = FailoverDelegate { engine, state in
            guard case .connected = state else { return }
            do {
                let _: UInt16 = try engine.callMethod("system_health", params: [String](), options: JSONRPCOptions(),
                                                      completion: nil as ((Result<String, Error>) -> Void)?)
                called.fulfill()
            } catch { XCTFail("unexpected enqueue error: \(error)") }
        }
        h.rpc.delegate = delegate
        h.rpc.connectIfNeeded()
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        wait(for: [called], timeout: 3)
    }

    func testAlreadyQueuedRetryCannotReconnectAfterExplicitDisconnect() {
        let h = FailoverHarness()
        h.rpc.mutex.lock(); h.rpc.changeState(.waitingReconnection(attempt: 7)); h.rpc.mutex.unlock()
        h.rpc.disconnectIfNeeded()
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        XCTAssertEqual(h.engine.starts, 0)
        h.rpc.mutex.lock()
        if case .notConnected = h.rpc.state {} else { XCTFail("cancelled timer restarted connection") }
        h.rpc.mutex.unlock()
    }

    func testStaleAuthorizationCannotCancelReusedPendingIdentifier() {
        let h = FailoverHarness()
        let old = FailoverAuthority(), current = FailoverAuthority()
        let done = expectation(description: "only matching authority cancels")
        let request = JSONRPCRequest(requestId: 42, data: Data(), options: JSONRPCOptions(writeAuthorization: current),
                                     responseHandler: FailoverHandler { error in
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent); done.fulfill()
        })
        h.rpc.mutex.lock()
        h.rpc.changeState(.connecting(attempt: 0))
        h.rpc.updateConnectionForRequest(request)
        h.rpc.mutex.unlock()
        h.rpc.cancelForIdentifier(42, writeAuthorization: old)
        h.rpc.mutex.lock(); XCTAssertEqual(h.rpc.pendingRequests.count, 1); h.rpc.mutex.unlock()
        h.rpc.cancelForIdentifier(42, writeAuthorization: current)
        wait(for: [done], timeout: 3)
        h.rpc.mutex.lock(); XCTAssertTrue(h.rpc.pendingRequests.isEmpty); h.rpc.mutex.unlock()
    }

    func testAllocatorExcludesActiveSubscriptionsAndRejectsExhaustion() throws {
        let h = FailoverHarness()
        for id in UInt16(1) ... UInt16.max where id != 42 {
            h.rpc.addSubscription(JSONRPCSubscription<String>(requestId: id, requestData: Data(),
                requestOptions: JSONRPCOptions(), updateClosure: { _ in }, failureClosure: { _, _ in }))
        }
        XCTAssertEqual(h.rpc.generateRequestId(), 42)
        h.rpc.addSubscription(JSONRPCSubscription<String>(requestId: 42, requestData: Data(),
            requestOptions: JSONRPCOptions(), updateClosure: { _ in }, failureClosure: { _, _ in }))
        XCTAssertEqual(h.rpc.generateRequestId(), 0)
        XCTAssertThrowsError(try h.rpc.callMethod("system_health", params: [String](), options: JSONRPCOptions(),
                                                completion: nil as ((Result<String, Error>) -> Void)?)) {
            XCTAssertEqual($0 as? JSONRPCEngineError, .unknownError)
        }
        XCTAssertTrue(h.rpc.pendingRequests.isEmpty)
    }

    func testSupersededRetryNotificationDoesNotRotateConnectedOrDisconnectedEngine() {
        for disconnect in [false, true] {
            let queue = DispatchQueue(label: "test.fearless.blocked-state")
            let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
            queue.async { entered.signal(); XCTAssertEqual(release.wait(timeout: .now() + 3), .success) }
            XCTAssertEqual(entered.wait(timeout: .now() + 3), .success)
            let h = FailoverHarness(queue: queue)
            let latest = expectation(description: "only latest state reaches delegate")
            let delegate = FailoverDelegate { _, state in
                if disconnect, case .notConnected = state { latest.fulfill() }
                else if !disconnect, case .connected = state { latest.fulfill() }
                else { XCTFail("superseded state escaped queued freshness check") }
            }
            h.rpc.delegate = delegate
            h.rpc.mutex.lock()
            h.rpc.changeState(.waitingReconnection(attempt: 7))
            h.rpc.changeState(.connected)
            h.rpc.mutex.unlock()
            if disconnect { h.rpc.disconnectIfNeeded() }
            release.signal()
            wait(for: [latest], timeout: 3)
            h.rpc.delegate = nil
        }
    }

    func testStateDelegatesRemainSerialWithConcurrentProcessingQueue() {
        let h = FailoverHarness(queue: DispatchQueue(label: "test.fearless.concurrent-state", attributes: .concurrent))
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), second = DispatchSemaphore(value: 0)
        let done = expectation(description: "second callback follows first")
        let delegate = FailoverDelegate { _, state in
            switch state {
            case .connecting:
                entered.signal()
                XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
            case .connected:
                second.signal(); done.fulfill()
            default: break
            }
        }
        h.rpc.delegate = delegate
        h.rpc.mutex.lock(); h.rpc.changeState(.connecting(attempt: 0)); h.rpc.mutex.unlock()
        XCTAssertEqual(entered.wait(timeout: .now() + 3), .success)
        h.rpc.mutex.lock(); h.rpc.changeState(.connected); h.rpc.mutex.unlock()
        XCTAssertEqual(second.wait(timeout: .now() + 0.05), .timedOut)
        release.signal()
        wait(for: [done], timeout: 3)
    }

    func testEachReplacementCreatesFreshFixtureAndPreservesPendingLegacyRead() throws {
        let h = FailoverHarness()
        var sockets = [Starscream.WebSocket]()
        h.rpc.replacementConnectionFactory = { request in
            let socket = Starscream.WebSocket(request: request, engine: FailoverEngine())
            sockets.append(socket)
            return socket
        }
        h.rpc.mutex.lock(); h.rpc.changeState(.connecting(attempt: 0)); h.rpc.mutex.unlock()
        let id: UInt16 = try h.rpc.callMethod("system_health", params: [String](), options: JSONRPCOptions(),
                                            completion: nil as ((Result<String, Error>) -> Void)?)
        let urls = [URL(string: "ws://127.0.0.1:10")!, URL(string: "ws://127.0.0.1:11")!]
        for url in urls { h.rpc.reconnect(url: url) }
        XCTAssertEqual(sockets.map { $0.request.url! }, urls)
        XCTAssertFalse(sockets[0] === sockets[1])
        XCTAssertNil(sockets[0].delegate)
        XCTAssertTrue(sockets[1].delegate === h.rpc)
        XCTAssertTrue(sockets[1].callbackQueue === h.rpc.completionQueue)
        XCTAssertEqual(sockets.compactMap { ($0.engine as? FailoverEngine)?.starts }, [1, 1])
        h.rpc.mutex.lock()
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
        h.rpc.mutex.unlock()
    }

    func testPublicReservationCannotBeAllocatedToRPCBeforeWatcherRegisters() throws {
        let h = FailoverHarness()
        for id in UInt16(1) ... UInt16.max where id != 42 && id != 43 {
            h.rpc.addSubscription(makeWatcher(id))
        }
        let watcherID = h.rpc.generateRequestId()
        XCTAssertTrue([42, 43].contains(watcherID))
        h.rpc.mutex.lock(); h.rpc.changeState(.connecting(attempt: 0)); h.rpc.mutex.unlock()
        let cancelled = expectation(description: "only guarded RPC is cancelled")
        let authority = FailoverAuthority()
        let rpcID: UInt16 = try h.rpc.callMethod("author_submitExtrinsic", params: ["fixture"],
            options: JSONRPCOptions(writeAuthorization: authority)) { (result: Result<String, Error>) in
            guard case .failure(let error) = result else { return XCTFail("expected cancellation") }
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent); cancelled.fulfill()
        }
        XCTAssertNotEqual(rpcID, watcherID)
        XCTAssertEqual(Set([rpcID, watcherID]), Set([UInt16(42), UInt16(43)]))
        let watcher = makeWatcher(watcherID)
        h.rpc.addSubscription(watcher)
        XCTAssertEqual(h.rpc.generateRequestId(), 0)
        h.rpc.cancelForIdentifier(rpcID, writeAuthorization: authority)
        wait(for: [cancelled], timeout: 3)
        h.rpc.mutex.lock()
        XCTAssertTrue(h.rpc.subscriptions[watcherID] === watcher)
        XCTAssertTrue(h.rpc.pendingRequests.isEmpty)
        h.rpc.mutex.unlock()
        XCTAssertEqual(h.rpc.generateRequestId(), rpcID)
    }

    func testConcurrentReservationsRegistrationAndRPCAllocationRemainDistinct() {
        let h = FailoverHarness()
        let lock = NSLock()
        var identifiers = [UInt16](), rpcIdentifiers = [UInt16]()
        DispatchQueue.concurrentPerform(iterations: 128) { _ in
            let identifier = h.rpc.generateRequestId()
            lock.lock(); identifiers.append(identifier); lock.unlock()
        }
        XCTAssertEqual(Set(identifiers).count, 128)
        XCTAssertFalse(identifiers.contains(0))
        h.rpc.mutex.lock(); h.rpc.changeState(.connecting(attempt: 0)); h.rpc.mutex.unlock()
        DispatchQueue.concurrentPerform(iterations: 128) { index in
            do {
                let id: UInt16 = try h.rpc.callMethod("system_health", params: [String](), options: JSONRPCOptions(),
                                                    completion: nil as ((Result<String, Error>) -> Void)?)
                lock.lock(); rpcIdentifiers.append(id); lock.unlock()
                h.rpc.addSubscription(makeWatcher(identifiers[index]))
            } catch { XCTFail("concurrent allocation failed: \(error)") }
        }
        XCTAssertEqual(Set(rpcIdentifiers).count, 128)
        XCTAssertTrue(Set(identifiers).isDisjoint(with: rpcIdentifiers))
        h.rpc.mutex.lock()
        XCTAssertEqual(Set(h.rpc.subscriptions.keys), Set(identifiers))
        XCTAssertEqual(Set(h.rpc.pendingRequests.map(\.requestId)), Set(rpcIdentifiers))
        h.rpc.mutex.unlock()
    }

    func testConflictingAndZeroSubscriptionRegistrationRejectsOnlyNewWatcher() {
        let h = FailoverHarness()
        let original = makeWatcher(42)
        h.rpc.addSubscription(original)
        h.rpc.addSubscription(original) // Idempotent registration is harmless.
        h.rpc.mutex.lock()
        h.rpc.changeState(.connecting(attempt: 0))
        h.rpc.updateConnectionForRequest(JSONRPCRequest(requestId: 100, data: Data(), options: JSONRPCOptions(), responseHandler: nil))
        h.rpc.send(request: JSONRPCRequest(requestId: 101, data: Data(), options: JSONRPCOptions(), responseHandler: nil))
        h.rpc.mutex.unlock()
        let rejected = expectation(description: "conflict rejected outside mutex")
        rejected.expectedFulfillmentCount = 4
        for id in [UInt16(0), 42, 100, 101] {
            h.rpc.addSubscription(JSONRPCSubscription<String>(requestId: id, requestData: Data(), requestOptions: JSONRPCOptions(),
                updateClosure: { _ in XCTFail("rejected watcher updated") }, failureClosure: { error, removed in
                    XCTAssertEqual(error as? JSONRPCEngineError, .unknownError)
                    XCTAssertTrue(removed)
                    XCTAssertNotEqual(h.rpc.generateRequestId(), 0) // No callback under engine mutex.
                    rejected.fulfill()
                }))
        }
        wait(for: [rejected], timeout: 3)
        h.rpc.mutex.lock()
        XCTAssertEqual(h.rpc.subscriptions.count, 1)
        XCTAssertTrue(h.rpc.subscriptions[42] === original)
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [100])
        XCTAssertNotNil(h.rpc.inProgressRequests[101])
        h.rpc.mutex.unlock()
    }

    private func makeWatcher(_ identifier: UInt16) -> JSONRPCSubscription<String> {
        JSONRPCSubscription<String>(requestId: identifier, requestData: Data(), requestOptions: JSONRPCOptions(),
            updateClosure: { _ in }, failureClosure: { _, _ in XCTFail("existing watcher must not be removed") })
    }
}

final class RPCRecoveryTests: XCTestCase {
    func testManualRetryAdvancesScheduledAttemptAndIgnoresRetiredTimer() throws {
        let h = FailoverHarness()
        let rpc: JSONRPCEngine = h.rpc
        let id = try rpc.callMethod("system_chain", params: [String](), completion: nil as ((Result<String, Error>) -> Void)?)
        h.rpc.didReceive(event: .timeout, client: h.socket)
        let retired = h.rpc.reconnectionScheduler
        rpc.connectIfNeeded()
        XCTAssertEqual(h.engine.starts, 1)
        rpc.retryNow()
        rpc.retryNow()
        XCTAssertEqual(h.engine.starts, 2)
        guard case .connecting(attempt: 1) = h.rpc.state else { return XCTFail("retry reset backoff") }
        h.rpc.didReceive(event: .timeout, client: h.socket)
        h.rpc.didTrigger(scheduler: retired)
        XCTAssertEqual(h.engine.starts, 2)
        guard case .waitingReconnection(attempt: 2) = h.rpc.state else { return XCTFail("late timer bypassed backoff") }
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        XCTAssertEqual(h.engine.starts, 3)
        h.rpc.didReceive(event: .timeout, client: h.socket)
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("rotation threshold lost") }
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
    }

    func testManualRetryRespectsOfflineStateAndDoesNotReplaceAnActiveSocket() {
        let manager = FailoverReachability()
        manager.isReachable = false
        let h = FailoverHarness(reachability: manager)
        h.rpc.retryNow()
        h.rpc.retryNow()
        XCTAssertEqual(h.engine.starts, 0)
        guard case .notReachable = h.rpc.state else { return XCTFail("unexpected offline start") }
        manager.isReachable = true
        h.rpc.retryNow()
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        h.rpc.retryNow()
        XCTAssertEqual(h.engine.starts, 1)
        guard case .connected = h.rpc.state else { return XCTFail("retry interrupted a healthy connection") }
    }

    func testRequestsDuringBackoffDoNotResetAttemptsOrPreventRotation() throws {
        let h = FailoverHarness()
        let rotation = expectation(description: "retry threshold reached")
        let delegate = FailoverDelegate { _, state in
            if case .waitingReconnection(attempt: 3) = state { rotation.fulfill() }
        }
        h.rpc.delegate = delegate
        h.rpc.connectIfNeeded()
        for attempt in 1 ... 3 {
            h.rpc.didReceive(event: .timeout, client: h.socket)
            _ = try h.rpc.callMethod("system_chain", params: [String](), completion: nil as ((Result<String, Error>) -> Void)?)
            h.rpc.connectIfNeeded()
            XCTAssertEqual(h.engine.starts, attempt)
            guard case let .waitingReconnection(value) = h.rpc.state else { return XCTFail("backoff cancelled") }
            XCTAssertEqual(value, attempt)
            if attempt < 3 { h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler) }
        }
        wait(for: [rotation], timeout: 3)
        XCTAssertEqual(h.rpc.pendingRequests.count, 3)
    }

    func testHandshakeTimeoutPreservesReadsAndSubscriptionsAndCancelsQueuedWrite() throws {
        let h = FailoverHarness()
        let read = expectation(description: "read resumed")
        let subscription = expectation(description: "subscription resumed")
        let cancelled = expectation(description: "guarded write never sent")
        let readID = try h.rpc.callMethod("system_chain", params: [String]()) { (result: Result<String, Error>) in
            XCTAssertEqual(try? result.get(), "chain")
            read.fulfill()
        }
        let subID = try h.rpc.subscribe("state_subscribeStorage", params: [String](), updateClosure: { (value: JSONRPCSubscriptionUpdate<String>) in
            XCTAssertEqual(value.params.result, "balance")
            subscription.fulfill()
        }, failureClosure: { _, _ in XCTFail("subscription lost") })
        _ = try h.rpc.callMethod("author_submitExtrinsic", params: ["signed"],
                                 options: JSONRPCOptions(writeAuthorization: FailoverAuthority())) { (result: Result<String, Error>) in
            guard case let .failure(error) = result else { return XCTFail("mutation replayed") }
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent)
            cancelled.fulfill()
        }
        h.rpc.didReceive(event: .timeout, client: h.socket)
        h.rpc.didReceive(event: .cancelled, client: h.socket)
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [readID, subID])
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertEqual(Set(h.rpc.inProgressRequests.keys), [readID, subID])
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(readID),"result":"chain"}"#), client: h.socket)
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(subID),"result":"remote"}"#), client: h.socket)
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","method":"state_storage","params":{"subscription":"remote","result":"balance"}}"#), client: h.socket)
        wait(for: [read, subscription, cancelled], timeout: 3)
    }

    func testConnectedTimeoutRestoresBothActiveAndUnacknowledgedSubscriptionsOnce() throws {
        let h = FailoverHarness()
        h.connect()
        let active = try h.rpc.subscribe("state_subscribeStorage", params: ["a"], updateClosure: { (_: String) in },
                                         failureClosure: { _, _ in XCTFail("active subscription dropped") })
        let pending = try h.rpc.subscribe("state_subscribeStorage", params: ["b"], updateClosure: { (_: String) in },
                                          failureClosure: { _, _ in XCTFail("unacknowledged subscription dropped") })
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(active),"result":"remote"}"#), client: h.socket)
        XCTAssertEqual(h.rpc.subscriptions[active]?.remoteId, "remote")
        h.rpc.didReceive(event: .timeout, client: h.socket)
        h.rpc.didReceive(event: .error(nil), client: h.socket)
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId).sorted(), [active, pending].sorted())
        XCTAssertNil(h.rpc.subscriptions[active]?.remoteId)
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertEqual(Set(h.rpc.inProgressRequests.keys), [active, pending])
    }

    func testTimeoutWithNoRetryPolicyEndsSubscriptionAndFailsRead() throws {
        let h = FailoverHarness(strategy: nil)
        let done = expectation(description: "read and subscription terminated")
        done.expectedFulfillmentCount = 2
        _ = try h.rpc.callMethod("system_chain", params: [String]()) { (result: Result<String, Error>) in
            guard case let .failure(error) = result else { return XCTFail("read succeeded unexpectedly") }
            XCTAssertEqual(error as? JSONRPCEngineError, .timeout)
            done.fulfill()
        }
        _ = try h.rpc.subscribe("state_subscribeStorage", params: [String](), updateClosure: { (_: String) in },
                                failureClosure: { error, removed in
            XCTAssertEqual(error as? JSONRPCEngineError, .timeout)
            XCTAssertTrue(removed)
            done.fulfill()
        })
        h.rpc.didReceive(event: .timeout, client: h.socket)
        wait(for: [done], timeout: 3)
        XCTAssertTrue(h.rpc.pendingRequests.isEmpty)
        XCTAssertTrue(h.rpc.subscriptions.isEmpty)
    }

    func testMissingOrFailedReachabilityNotifierStillConnectsAndRetries() {
        let manager = FailoverReachability()
        manager.isReachable = false
        manager.startFails = true
        for reachability in [nil, manager] {
            let h = FailoverHarness(reachability: reachability)
            h.rpc.connectIfNeeded()
            XCTAssertEqual(h.engine.starts, 1)
            h.rpc.didReceive(event: .error(nil), client: h.socket)
            h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
            XCTAssertEqual(h.engine.starts, 2)
            guard case .connecting(attempt: 1) = h.rpc.state else { return XCTFail("retry stalled") }
        }
    }

    func testOfflineStartupAndNetworkLossRecoverOnlyWhileActive() throws {
        let manager = FailoverReachability()
        manager.isReachable = false
        let h = FailoverHarness(reachability: manager)
        let id = try h.rpc.callMethod("system_chain", params: [String](), completion: nil as ((Result<String, Error>) -> Void)?)
        XCTAssertEqual(h.engine.starts, 0)
        manager.isReachable = true
        XCTAssertEqual(h.engine.starts, 1)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertNotNil(h.rpc.inProgressRequests[id])
        manager.isReachable = false
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        h.rpc.didReceive(event: .timeout, client: h.socket)
        guard case .notReachable = h.rpc.state else { return XCTFail("stale event revived offline socket") }
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
        manager.isReachable = true
        manager.isReachable = true
        XCTAssertEqual(h.engine.starts, 2)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertNotNil(h.rpc.inProgressRequests[id])
        h.rpc.didReceive(event: .cancelled, client: h.socket)
        manager.isReachable = false
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        XCTAssertEqual(h.engine.starts, 2)
        manager.isReachable = true
        XCTAssertEqual(h.engine.starts, 3)
        manager.isReachable = false
        h.rpc.disconnectIfNeeded()
        manager.isReachable = true
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertEqual(h.engine.starts, 3)
        guard case .notConnected = h.rpc.state else { return XCTFail("explicit stop was ignored") }
    }
}

final class RPCHealthTests: XCTestCase {
    func testValidRepliesFollowedByImmediateCloseStillReachRotationThreshold() throws {
        for interval: TimeInterval in [0, 30] {
            let h = FailoverHarness(pingInterval: interval)
            h.connect()
            for attempt in 1 ... 3 {
                if interval > 0 {
                    try h.respondToProbes()
                } else {
                    let readID = try h.rpc.callMethod("system_chain", params: [String]()) { (_: Result<String, Error>) in }
                    h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(readID),"result":"chain"}"#), client: h.socket)
                    h.rpc.completionQueue.sync {}
                }
                XCTAssertTrue(h.rpc.hasReceivedRPCResponse, "dial confirmation should be immediate")
                h.rpc.didReceive(event: .disconnected("closed after valid RPC", 1006), client: h.socket)
                guard case let .waitingReconnection(value) = h.rpc.state else { return XCTFail("missing retry") }
                XCTAssertEqual(value, attempt)
                if attempt < 3 {
                    h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
                    h.rpc.didReceive(event: .connected([:]), client: h.socket)
                }
            }
        }
    }

    func testSilentFinalitySubscriptionRotatesDespiteWorkingStorageAndRestoresBoth() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let heads = try h.subscribe(to: "chain_subscribeFinalizedHeads", remoteID: "heads")
        let storage = try h.subscribe(to: "state_subscribeStorage", remoteID: "account")
        for hash in ["0x01", "0x02", "0x02", "0x01"] {
            h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","method":"state_storage","params":{"subscription":"account","result":"balance"}}"#), client: h.socket)
            try h.respondToProbes(head: #""result":"\#(hash)""#)
            h.tick()
            guard case .connected = h.rpc.state else { return XCTFail("duplicate hashes caused early rotation") }
        }
        try h.respondToProbes(head: #""result":"0x03""#)
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("silent subscription retained") }
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId).sorted(), [heads, storage].sorted())
        XCTAssertNil(h.rpc.subscriptions[heads]?.remoteId)
        XCTAssertNil(h.rpc.subscriptions[storage]?.remoteId)
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertEqual(h.rpc.inProgressRequests.count, 4, "two subscriptions and two fresh probes")
        XCTAssertNotNil(h.rpc.inProgressRequests[heads])
        XCTAssertNotNil(h.rpc.inProgressRequests[storage])
    }

    func testMatchingFinalityPushResetsGraceAndSlowChainDoesNotCauseRotation() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        _ = try h.subscribe(to: "chain_subscribeFinalizedHeads", remoteID: "heads")
        for _ in 1 ... 10 {
            try h.respondToProbes()
            h.tick()
        }
        for index in 2 ... 6 {
            try h.respondToProbes(head: #""result":"0x0\#(index)""#)
            h.tick()
            h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","method":"chain_finalizedHead","params":{"subscription":"heads","result":"newHead"}}"#), client: h.socket)
            h.rpc.completionQueue.sync {}
        }
        guard case .connected = h.rpc.state else { return XCTFail("healthy subscription was rotated") }
    }

    func testOneWorkingFinalityStreamCannotHideAnotherSilentStream() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        _ = try h.subscribe(to: "chain_subscribeFinalizedHeads", remoteID: "working")
        _ = try h.subscribe(to: "chain_subscribeFinalizedHeads", remoteID: "silent")
        for index in 1 ... 3 {
            h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","method":"chain_finalizedHead","params":{"subscription":"working","result":"newHead"}}"#), client: h.socket)
            try h.respondToProbes(head: #""result":"0x0\#(index)""#)
            h.tick()
        }
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("missed silent second subscription") }
    }

    func testNoFinalityWatchBeforeAcknowledgementOrAfterUnsubscribe() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let id = try h.subscribe(to: "chain_subscribeFinalizedHeads", remoteID: nil)
        for index in 1 ... 4 {
            try h.respondToProbes(head: #""result":"0x0\#(index)""#, excluding: [id])
            h.tick()
        }
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(id),"result":"heads"}"#), client: h.socket)
        for index in 5 ... 6 {
            try h.respondToProbes(head: #""result":"0x0\#(index)""#)
            h.tick()
        }
        try h.rpc.unsubsribe(id)
        let stop = try XCTUnwrap(h.rpc.inProgressRequests.values.first { request in
            let info = try JSONDecoder().decode(JSONRPCInfo<[String]>.self, from: request.data)
            return info.method == "chain_unsubscribeFinalizedHeads"
        })
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(stop.requestId),"result":true}"#), client: h.socket)
        for index in 7 ... 10 {
            try h.respondToProbes(head: #""result":"0x0\#(index)""#)
            h.tick()
        }
        guard case .connected = h.rpc.state else { return XCTFail("inactive subscription caused recovery") }
    }

    func testRepeatedUpgradesWithoutAnyValidRPCResponseReachRotationThreshold() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        for attempt in 1 ... 3 {
            // Each socket must probe immediately. Neither an unsolicited
            // result, a correlated error nor an undecodable result is proof.
            XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
            h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":0,"result":"unsolicited"}"#), client: h.socket)
            try h.respondToProbes(health: #""error":{"code":-32000,"message":"busy"}"#, head: #""result":false"#)
            XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
            h.rpc.didReceive(event: .disconnected("closed after upgrade", 1006), client: h.socket)
            guard case let .waitingReconnection(value) = h.rpc.state else { return XCTFail("no retry") }
            XCTAssertEqual(value, attempt)
            if attempt < 3 {
                h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
                h.rpc.didReceive(event: .connected([:]), client: h.socket)
            }
        }
    }

    func testFirstVerifiedRPCSignalIsOncePerSocketAndClearsPreviousRetryCount() throws {
        let h = FailoverHarness(pingInterval: 30)
        let confirmed = expectation(description: "one signal per connected session")
        confirmed.expectedFulfillmentCount = 2
        confirmed.assertForOverFulfill = true
        let delivered = DispatchSemaphore(value: 0)
        let delegate = FailoverDelegate { _, _ in }
        delegate.onResponse = { engine in
            XCTAssertTrue(engine.hasReceivedRPCResponse)
            confirmed.fulfill()
            delivered.signal()
        }
        h.rpc.delegate = delegate
        h.rpc.connectIfNeeded()
        h.rpc.didReceive(event: .timeout, client: h.socket)
        for _ in 1 ... 2 {
            h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
            h.rpc.didReceive(event: .connected([:]), client: h.socket)
            XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
            try h.respondToProbes()
            XCTAssertEqual(delivered.wait(timeout: .now() + 3), .success)
            h.tick()
            try h.respondToProbes()
            XCTAssertTrue(h.rpc.hasReceivedRPCResponse)
            h.rpc.didReceive(event: .error(nil), client: h.socket)
            XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
            guard case .waitingReconnection(attempt: 1) = h.rpc.state else { return XCTFail("retry count did not reset") }
        }
        wait(for: [confirmed], timeout: 3)
    }

    func testSubscriptionAcknowledgementAndReadCanVerifyWithoutPeriodicProbes() throws {
        let h = FailoverHarness()
        h.connect()
        XCTAssertTrue(h.rpc.inProgressRequests.isEmpty)
        let subID = try h.rpc.subscribe("state_subscribeStorage", params: [String](), updateClosure: { (_: String) in },
                                        failureClosure: { _, _ in XCTFail("subscription failure") })
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(subID),"result":"remote"}"#), client: h.socket)
        XCTAssertTrue(h.rpc.hasReceivedRPCResponse)
        h.rpc.didReceive(event: .error(nil), client: h.socket)
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
        let readID = try h.rpc.callMethod("system_chain", params: [String]()) { (_: Result<String, Error>) in }
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(readID),"result":"chain"}"#), client: h.socket)
        h.rpc.completionQueue.sync {}
        XCTAssertTrue(h.rpc.hasReceivedRPCResponse)
    }

    func testUnresponsiveRPCBoundsInflightProbesAndRotatesWithoutReplayingGuardedWrite() throws {
        let h = NetworkHarness(pingInterval: 30)
        let sent = expectation(description: "authorized handoff")
        let unknown = expectation(description: "handed-off write is unresolved")
        h.transport.onSend = { sent.fulfill() }
        _ = try h.call { result in
            guard case let .failure(error) = result else { return XCTFail("unexpected success") }
            XCTAssertEqual(error as? JSONRPCEngineError, .submissionOutcomeUnknown)
            unknown.fulfill()
        }
        wait(for: [sent], timeout: 3)
        let id = try h.rpc.callMethod("system_chain", params: [String](), completion: nil as ((Result<String, Error>) -> Void)?)
        for _ in 1 ... 2 {
            h.rpc.didTrigger(scheduler: h.rpc.pingScheduler)
            XCTAssertEqual(h.rpc.inProgressRequests.count, 4, "only two probes may be outstanding")
        }
        h.rpc.didTrigger(scheduler: h.rpc.pingScheduler)
        wait(for: [unknown], timeout: 3)
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("no rotation") }
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
        XCTAssertTrue(h.rpc.inProgressRequests.isEmpty)
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.writer.didReceiveHTTP(event: .success([:]))
        XCTAssertEqual(h.ready.signal.wait(timeout: .now() + 3), .success)
        h.drain()
        XCTAssertEqual(h.transport.sent.count, 1)
        let requests = h.rpc.inProgressRequests.values
        XCTAssertEqual(requests.count, 3, "read plus fresh probe pair")
        XCTAssertEqual(requests.filter(\.options.resendOnReconnect).map(\.requestId), [id])
        XCTAssertTrue(requests.allSatisfy { $0.options.writeAuthorization == nil })
    }

    func testDelayedReplyAndUnsupportedOptionalMethodDoNotPenalizeHealthySocket() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        h.tick()
        h.tick()
        try h.respondToProbes()
        h.tick()
        let unsupported = #""error":{"code":-32601,"message":"method not found"}"#
        for _ in 1 ... 4 {
            try h.respondToProbes(head: unsupported)
            h.tick()
            try h.respondToProbes(health: unsupported)
            h.tick()
        }
        guard case .connected = h.rpc.state else { return XCTFail("healthy RPC was rotated") }
    }

    func testHealthRPCFailuresMustBeConsecutiveBeforeRecovery() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let failure = #""error":{"code":-32000,"message":"unavailable"}"#
        for _ in 1 ... 2 {
            try h.respondToProbes(health: failure)
            h.tick()
        }
        try h.respondToProbes()
        h.tick()
        for _ in 1 ... 3 {
            try h.respondToProbes(health: failure)
            h.tick()
        }
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("RPC errors ignored") }
    }

    func testSustainedSyncingOrNoRequiredPeersRotatesAfterThreeMinutes() throws {
        for issue in [#""result":{"isSyncing":true,"peers":2,"shouldHavePeers":true}"#,
                      #""result":{"isSyncing":false,"peers":0,"shouldHavePeers":true}"#] {
            let h = FailoverHarness(pingInterval: 30)
            h.connect()
            for _ in 1 ... 5 {
                try h.respondToProbes(health: issue)
                h.tick()
            }
            try h.respondToProbes(health: #""result":{"isSyncing":false,"peers":0,"shouldHavePeers":false}"#)
            h.tick()
            for _ in 1 ... 6 {
                try h.respondToProbes(health: issue)
                h.tick()
            }
            guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("syncing node retained") }
        }
    }

    func testStaleFinalityRequiresThirtyObservedMinutesAndRestartsOnHeadProgress() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        for _ in 1 ... 60 {
            try h.respondToProbes()
            h.tick()
        }
        for _ in 1 ... 61 {
            try h.respondToProbes(head: #""result":"0x02""#)
            h.tick()
        }
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("stale node retained") }
    }

    func testQueuedProbeFailureFromOldSessionDoesNotContaminateNewSession() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let oldID = try h.rpc.callMethod("system_chain", params: [String]()) { (_: Result<String, Error>) in }
        h.rpc.completionQueue.suspend()
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(oldID),"result":"old"}"#), client: h.socket)
        h.rpc.didReceive(event: .timeout, client: h.socket)
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.rpc.didReceive(event: .connected([:]), client: h.socket)
        h.rpc.completionQueue.resume()
        h.rpc.completionQueue.sync {}
        XCTAssertFalse(h.rpc.hasReceivedRPCResponse)
        let current = Set(h.rpc.inProgressRequests.keys)
        h.tick()
        XCTAssertEqual(Set(h.rpc.inProgressRequests.keys), current)
        try h.respondToProbes()
        h.tick()
        XCTAssertEqual(h.rpc.inProgressRequests.count, 2)
        guard case .connected = h.rpc.state else { return XCTFail("old probe poisoned new session") }
    }
}

final class RPCSubscriptionStartupTests: XCTestCase {
    private struct Storage: Decodable { let changes: [[String?]] }
    private struct Runtime: Decodable {
        let specVersion: UInt32
        let transactionVersion: UInt32
    }

    private let version = #"{"specVersion":42,"transactionVersion":1}"#
    private let snapshot = #"{"changes":[["0xab",null],["0xcd","0x55"]]}"#

    private func subscribe(
        _ h: FailoverHarness,
        storage: Bool,
        update: @escaping () -> Void = {},
        failure: @escaping (Error, Bool) -> Void = { _, _ in XCTFail("unexpected terminal subscription failure") }
    ) throws -> UInt16 {
        if storage {
            return try h.rpc.subscribe("state_subscribeStorage", params: [["0xAB", "0xcd"]],
                                       updateClosure: { (_: JSONRPCSubscriptionUpdate<Storage>) in update() }, failureClosure: failure)
        }
        return try h.rpc.subscribe("state_subscribeRuntimeVersion", params: [String](),
                                   updateClosure: { (_: JSONRPCSubscriptionUpdate<Runtime>) in update() }, failureClosure: failure)
    }

    private func acknowledge(_ h: FailoverHarness, id: UInt16, remote: String) {
        h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(id),"result":"\#(remote)"}"#), client: h.socket)
    }

    private func notify(_ h: FailoverHarness, method: String, remote: String, result: String, drain: Bool = true) {
        let data = #"{"jsonrpc":"2.0","method":"\#(method)","params":{"subscription":"\#(remote)","result":\#(result)}}"#
        h.rpc.didReceive(event: .text(data), client: h.socket)
        if drain { h.rpc.completionQueue.sync {} }
    }

    private func advance(_ h: FailoverHarness, times: Int, ignoring: Set<UInt16> = []) throws {
        for _ in 0 ..< times {
            try h.respondToProbes(excluding: ignoring)
            h.tick()
        }
    }

    func testMissingAcknowledgementOrSnapshotRotatesAndRestartsEachWalletStreamOnce() throws {
        for storage in [false, true] {
            for acknowledged in [false, true] {
                let h = FailoverHarness(pingInterval: 30)
                let id = try subscribe(h, storage: storage)
                h.connect()
                if acknowledged { acknowledge(h, id: id, remote: "old") }
                try advance(h, times: 2, ignoring: [id])
                guard case .connected = h.rpc.state else { return XCTFail("startup grace was cut short") }
                try advance(h, times: 1, ignoring: [id])
                guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("stream never started") }
                XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
                XCTAssertNil(h.rpc.subscriptions[id]?.remoteId)
                h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
                h.rpc.didReceive(event: .connected([:]), client: h.socket)
                XCTAssertNotNil(h.rpc.inProgressRequests[id])
                acknowledge(h, id: id, remote: "new")
                if storage {
                    notify(h, method: "state_storage", remote: "new", result: snapshot)
                } else {
                    notify(h, method: "state_runtimeVersion", remote: "new", result: version)
                }
                try advance(h, times: 5)
                guard case .connected = h.rpc.state else { return XCTFail("quiet healthy subscription rotated") }
            }
        }
    }

    func testStorageRequiresEveryRequestedKeyButAcceptsNullAndSplitInitialValues() throws {
        for complete in [false, true] {
            let h = FailoverHarness(pingInterval: 30)
            h.connect()
            let id = try subscribe(h, storage: true)
            acknowledge(h, id: id, remote: "storage")
            notify(h, method: "state_storage", remote: "storage", result: #"{"changes":[["0xab",null],["0xef","0x01"]]}"#)
            try advance(h, times: 2)
            if complete {
                notify(h, method: "state_storage", remote: "storage", result: #"{"changes":[["0xcd","0x02"]]}"#)
                try advance(h, times: 5)
                guard case .connected = h.rpc.state else { return XCTFail("complete keyed snapshot rejected") }
            } else {
                try advance(h, times: 1)
                guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("missing key ignored") }
            }
        }
    }

    func testMalformedOrUnrelatedNotificationsDoNotConfirmRuntimeVersion() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let id = try subscribe(h, storage: false)
        acknowledge(h, id: id, remote: "runtime")
        notify(h, method: "state_runtimeVersion", remote: "runtime", result: "{}")
        notify(h, method: "state_runtimeVersion", remote: "runtime", result: #"{"specVersion":42}"#)
        notify(h, method: "state_storage", remote: "runtime", result: version)
        notify(h, method: "state_runtimeVersion", remote: "another", result: version)
        try advance(h, times: 3)
        guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("runtime never arrived") }
    }

    func testStorageDeadlineRequiresWholeHexBytesOrNull() throws {
        for value in ["0x8", "0xGG", "0xＦＦ", "12", "", "0x", "0xABcd"] {
            let h = FailoverHarness(pingInterval: 30)
            h.connect()
            let id = try subscribe(h, storage: true)
            acknowledge(h, id: id, remote: "storage")
            let result = #"{"changes":[["0xcd","\#(value)"],["0xab",null]]}"#
            notify(h, method: "state_storage", remote: "storage", result: result)
            try advance(h, times: 3)
            if value == "0x" || value == "0xABcd" {
                guard case .connected = h.rpc.state else { return XCTFail("valid storage bytes rejected") }
            } else {
                guard case .waitingReconnection(attempt: 3) = h.rpc.state else {
                    return XCTFail("invalid value \(value) cleared the deadline")
                }
            }
        }
    }

    func testWalletNotificationsRequireMatchingMethodBeforeAndAfterInitialUpdate() throws {
        for storage in [false, true] {
            let h = FailoverHarness(pingInterval: 30)
            h.connect()
            var delivered = 0
            let id = try subscribe(h, storage: storage, update: { delivered += 1 })
            let correct = storage ? "state_storage" : "state_runtimeVersion"
            let wrong = storage ? "state_runtimeVersion" : "state_storage"
            let result = storage ? snapshot : version
            // Both notifications precede the acknowledgement and have decodable data.
            notify(h, method: wrong, remote: "early", result: result)
            notify(h, method: correct, remote: "early", result: result)
            XCTAssertEqual(delivered, 0)
            acknowledge(h, id: id, remote: "early")
            h.rpc.completionQueue.sync {}
            XCTAssertEqual(delivered, 1)
            try advance(h, times: 4)
            notify(h, method: wrong, remote: "early", result: result)
            XCTAssertEqual(delivered, 1)
            notify(h, method: correct, remote: "early", result: result)
            XCTAssertEqual(delivered, 2)
        }
    }

    func testQueuedWalletNotificationIgnoredAfterUnsubscribeOrReconnectWithReusedID() throws {
        for storage in [false, true] {
            for reconnect in [false, true] {
                let h = FailoverHarness(pingInterval: 30)
                h.connect()
                var delivered = 0
                let id = try subscribe(h, storage: storage, update: { delivered += 1 })
                let method = storage ? "state_storage" : "state_runtimeVersion"
                let result = storage ? snapshot : version
                acknowledge(h, id: id, remote: "same")
                do {
                    h.rpc.completionQueue.suspend()
                    defer { h.rpc.completionQueue.resume() }
                    notify(h, method: method, remote: "same", result: result, drain: false)
                    if reconnect {
                        h.rpc.didReceive(event: .timeout, client: h.socket)
                        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
                        h.rpc.didReceive(event: .connected([:]), client: h.socket)
                        acknowledge(h, id: id, remote: "same")
                    } else {
                        try h.rpc.unsubsribe(id)
                    }
                }
                h.rpc.completionQueue.sync {}
                XCTAssertEqual(delivered, 0)
                if reconnect {
                    notify(h, method: method, remote: "same", result: result)
                    XCTAssertEqual(delivered, 1)
                }
            }
        }
    }

    func testUnfilteredStorageIsAllowedToRemainQuietAfterAcknowledgement() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        _ = try h.subscribe(to: "state_subscribeStorage", remoteID: "unfiltered")
        try advance(h, times: 5)
        guard case .connected = h.rpc.state else { return XCTFail("unfiltered storage may have no initial value") }
    }

    func testCancellationBeforeAckAndUnsubscribeBeforeSnapshotRetireStartupDeadline() throws {
        let h = FailoverHarness(pingInterval: 30)
        h.connect()
        let pending = try subscribe(h, storage: false)
        let active = try subscribe(h, storage: true)
        acknowledge(h, id: active, remote: "storage")
        h.rpc.cancelForIdentifier(pending)
        try h.rpc.unsubsribe(active)
        acknowledge(h, id: pending, remote: "late")
        h.rpc.completionQueue.sync {}
        XCTAssertTrue(h.rpc.subscriptions.isEmpty)
        let stops = try h.rpc.inProgressRequests.values.filter {
            try JSONDecoder().decode(JSONRPCInfo<[String]>.self, from: $0.data).method.hasPrefix("state_unsubscribe")
        }
        XCTAssertEqual(stops.count, 2)
        for stop in stops {
            h.rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(stop.requestId),"result":true}"#), client: h.socket)
        }
        try advance(h, times: 5)
        guard case .connected = h.rpc.state else { return XCTFail("cancelled subscriptions caused recovery") }
        h.rpc.didReceive(event: .timeout, client: h.socket)
        XCTAssertTrue(h.rpc.pendingRequests.isEmpty)
    }

    func testSubscriptionRejectionRecoversWithoutReplayingAnAcceptedWrite() throws {
        let h = NetworkHarness(pingInterval: 30)
        let sent = expectation(description: "authorized handoff")
        let unknown = expectation(description: "handed-off write remains unresolved")
        h.transport.onSend = { sent.fulfill() }
        _ = try h.call { result in
            guard case let .failure(error) = result else { return XCTFail("unexpected success") }
            XCTAssertEqual(error as? JSONRPCEngineError, .submissionOutcomeUnknown)
            unknown.fulfill()
        }
        wait(for: [sent], timeout: 3)
        let id = try h.rpc.subscribe("state_subscribeRuntimeVersion", params: [String](),
                                     updateClosure: { (_: JSONRPCSubscriptionUpdate<Runtime>) in },
                                     failureClosure: { _, _ in XCTFail("lost runtime subscription") })
        let rejection = #"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32000,"message":"overloaded"}}"#
        h.rpc.didReceive(event: .text(rejection), client: h.socket)
        wait(for: [unknown], timeout: 3)
        XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
        h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
        h.writer.didReceiveHTTP(event: .success([:]))
        XCTAssertEqual(h.ready.signal.wait(timeout: .now() + 3), .success)
        h.drain()
        XCTAssertEqual(h.transport.sent.count, 1)
        XCTAssertEqual(h.rpc.inProgressRequests.values.filter(\.options.resendOnReconnect).map(\.requestId), [id])
    }

    func testExplicitRejectionsAreBoundedAndClientErrorsAreTerminalImmediately() throws {
        for (code, attempts) in [(-32601, 3), (-32000, 3), (-32602, 1), (-32600, 1), (-32700, 1)] {
            let h = FailoverHarness(pingInterval: 30)
            h.connect()
            let terminal = expectation(description: "terminal error \(code)")
            terminal.assertForOverFulfill = true
            let id = try subscribe(h, storage: true, failure: { error, removed in
                XCTAssertEqual((error as? JSONRPCError)?.code, code)
                XCTAssertTrue(removed)
                terminal.fulfill()
            })
            for attempt in 1 ... attempts {
                let error = #"{"jsonrpc":"2.0","id":\#(id),"error":{"code":\#(code),"message":"rejected"}}"#
                h.rpc.didReceive(event: .text(error), client: h.socket)
                if attempt < attempts {
                    guard case .waitingReconnection(attempt: 3) = h.rpc.state else { return XCTFail("provider rejection dropped") }
                    XCTAssertEqual(h.rpc.pendingRequests.map(\.requestId), [id])
                    h.rpc.didTrigger(scheduler: h.rpc.reconnectionScheduler)
                    h.rpc.didReceive(event: .connected([:]), client: h.socket)
                }
            }
            wait(for: [terminal], timeout: 3)
            XCTAssertTrue(h.rpc.subscriptions.isEmpty)
            try advance(h, times: 5)
            guard case .connected = h.rpc.state else { return XCTFail("terminal rejection kept retrying") }
        }
    }
}

private final class FailoverAuthority: JSONRPCWriteAuthorizing {
    func authorize(_ handoff: () throws -> Void) throws { try handoff() }
}
private final class FailoverHandler: JSONRPCResponseHandling {
    let error: (Error) -> Void
    init(_ error: @escaping (Error) -> Void) { self.error = error }
    func handle(data: Data) { XCTFail("unexpected response") }
    func handle(error: Error) { self.error(error) }
}
private final class FailoverDelegate: WebSocketEngineDelegate {
    var onResponse: ((WebSocketEngine) -> Void)?
    let change: (WebSocketEngine, WebSocketEngine.State) -> Void
    func webSocketDidReceiveFirstResponse(engine: WebSocketEngine) { onResponse?(engine) }
    init(_ change: @escaping (WebSocketEngine, WebSocketEngine.State) -> Void) { self.change = change }
    func webSocketDidChangeState(engine: WebSocketEngine, from oldState: WebSocketEngine.State, to newState: WebSocketEngine.State) {
        change(engine, newState)
    }
}
private final class FailoverReachability: ReachabilityManagerProtocol {
    var isReachable = true {
        didSet { listener?.didChangeReachability(by: self) }
    }
    var startFails = false
    private weak var listener: ReachabilityListenerDelegate?
    func add(listener: ReachabilityListenerDelegate) throws {
        if startFails { throw URLError(.notConnectedToInternet) }
        self.listener = listener
    }
    func remove(listener: ReachabilityListenerDelegate) { self.listener = nil }
}
private struct SlowReconnect: ReconnectionStrategyProtocol {
    func reconnectAfter(attempt: Int) -> TimeInterval? { 60 }
}
private final class FailoverEngine: Engine {
    var starts = 0
    func register(delegate: EngineDelegate) {}
    func start(request: URLRequest) { starts += 1 }
    func stop(closeCode: UInt16) {}
    func forceStop() {}
    func write(data: Data, opcode: FrameOpCode, completion: (() -> Void)?) { completion?() }
    func write(string: String, completion: (() -> Void)?) { completion?() }
}
private final class FailoverHarness {
    let rpc: WebSocketEngine
    let socket: Starscream.WebSocket
    let engine = FailoverEngine()
    init(
        queue: DispatchQueue = DispatchQueue(label: "test.fearless.failover"),
        reachability: ReachabilityManagerProtocol? = FailoverReachability(),
        strategy: ReconnectionStrategyProtocol? = SlowReconnect(),
        pingInterval: TimeInterval = 0
    ) {
        let url = URL(string: "ws://127.0.0.1:9")!
        rpc = WebSocketEngine(connectionName: "fixture", url: url, reachabilityManager: reachability,
                              reconnectionStrategy: strategy, processingQueue: queue, autoconnect: false, pingInterval: pingInterval)
        socket = Starscream.WebSocket(request: URLRequest(url: url), engine: engine)
        socket.callbackQueue = queue; socket.delegate = rpc
        rpc.connection = socket
    }

    func connect() {
        rpc.connectIfNeeded()
        rpc.didReceive(event: .connected([:]), client: socket)
    }

    func tick() {
        rpc.didTrigger(scheduler: rpc.pingScheduler)
    }

    func subscribe(to method: String, remoteID: String?) throws -> UInt16 {
        let id = try rpc.subscribe(method, params: [String](), updateClosure: { (_: JSONRPCSubscriptionUpdate<String>) in },
                                   failureClosure: { _, _ in XCTFail("subscription failed") })
        if let remoteID {
            rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(id),"result":"\#(remoteID)"}"#), client: socket)
        }
        return id
    }

    func respondToProbes(
        health: String = #""result":{"isSyncing":false,"peers":2,"shouldHavePeers":true}"#,
        head: String = #""result":"0x01""#,
        excluding excluded: Set<UInt16> = []
    ) throws {
        let requests = rpc.inProgressRequests.values.filter { !excluded.contains($0.requestId) }
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            let info = try JSONDecoder().decode(JSONRPCInfo<[String]>.self, from: request.data)
            XCTAssertTrue(info.params.isEmpty)
            XCTAssertFalse(request.options.resendOnReconnect)
            let field: String
            switch info.method {
            case "system_health": field = health
            case "chain_getFinalizedHead": field = head
            default: return XCTFail("Unexpected probe \(info.method)")
            }
            rpc.didReceive(event: .text(#"{"jsonrpc":"2.0","id":\#(info.identifier),\#(field)}"#), client: socket)
        }
        rpc.completionQueue.sync {}
    }

    deinit {
        rpc.delegate = nil
        rpc.disconnectIfNeeded()
        rpc.connection.delegate = nil
        rpc.connection.forceDisconnect()
    }
}

/// An actual loopback TCP peer records the replacement's HTTP upgrade request.
/// It intentionally never approves the handshake, so no RPC frame can be sent.
private final class LocalHandshakeEndpoint {
    let listener: NWListener
    let handshakeReceived: XCTestExpectation
    let url: URL
    private let queue = DispatchQueue(label: "test.fearless.failover.peer")
    private var peer: NWConnection?
    init(test: XCTestCase) throws {
        listener = try NWListener(using: .tcp, on: .any)
        handshakeReceived = test.expectation(description: "replacement starts a fresh HTTP handshake")
        let ready = test.expectation(description: "local listener ready")
        listener.newConnectionHandler = { peer in peer.cancel(); XCTFail("fixture connected before initialization") }
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        listener.start(queue: queue)
        test.wait(for: [ready], timeout: 3)
        url = URL(string: "ws://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)")!
        listener.newConnectionHandler = { [weak self] peer in
            guard let self = self else { return }
            self.peer = peer
            peer.start(queue: self.queue)
            peer.receive(minimumIncompleteLength: 4, maximumLength: 4096) { [weak self] data, _, _, error in
                XCTAssertNil(error)
                XCTAssertTrue(String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET ") == true)
                self?.handshakeReceived.fulfill()
            }
        }
    }
    func close() { queue.sync { peer?.cancel(); listener.cancel() } }
}
