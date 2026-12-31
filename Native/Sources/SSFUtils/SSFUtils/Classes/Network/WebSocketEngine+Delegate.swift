import Foundation
import Starscream

extension WebSocketEngine: WebSocketDelegate {
    public func didReceive(event: WebSocketEvent, client: WebSocketClient) {
        mutex.lock()
        defer { mutex.unlock() }
        // A late callback from a replaced endpoint cannot settle or cancel a
        // request on the current connection, even if a UInt16 ID is reused.
        guard client === connection else { return }

        switch event {
        case let .binary(data):
            guard case .connected = state else { return }
            handleBinaryEvent(data: data)
        case let .text(string):
            guard case .connected = state else { return }
            handleTextEvent(string: string)
        case .connected:
            guard case .connecting = state else { return }
            handleConnectedEvent()
        case let .disconnected(reason, code):
            logger?.warning("Disconnected with code \(code): \(reason)")
            handleFailure(.remoteCancelled)
        case let .error(error):
            logger?.error("Socket error: \(String(describing: error))")
            handleFailure(.clientCancelled)
        case .cancelled:
            handleFailure(.clientCancelled)
        case .timeout:
            handleFailure(.timeout)
        case let .waiting(error):
            logger?.warning("Socket waiting: \(error.localizedDescription)")
            handleFailure(.remoteCancelled)
        default:
            logger?.warning("Unhandled event \(event)")
        }
    }

    private func handleFailure(_ error: JSONRPCEngineError) {
        switch state {
        case let .connecting(attempt):
            // Preserve queued reads and subscriptions awaiting a remote ID.
            // The retry path separately cancels guarded writes as unsent.
            connection.forceDisconnect()
            scheduleReconnectionOrDisconnect(attempt + 1, after: error)
        case .connected:
            recoverConnection(after: error)
        default:
            break
        }
    }

    private func handleBinaryEvent(data: Data) {
        if let decodedString = String(data: data, encoding: .utf8) {
            logger?.debug("Did receive data: \(decodedString.prefix(1024))")
        }

        process(data: data)
    }

    private func handleTextEvent(string: String) {
        logger?.debug("Did receive text: \(string.prefix(1024))")
        if let data = string.data(using: .utf8) {
            process(data: data)
        } else {
            logger?.warning("Unsupported text event: \(string)")
        }
    }

    private func handleConnectedEvent() {
        logger?.debug("connection established")

        changeState(.connected)
        sendAllPendingRequests()
        sendPing()
        schedulePingIfNeeded()
    }
}

extension WebSocketEngine: ReachabilityListenerDelegate {
    public func didChangeReachability(by manager: ReachabilityManagerProtocol) {
        mutex.lock()
        defer { mutex.unlock() }

        if manager.isReachable {
            if case .notReachable = state {
                startConnecting(0)
            }
            return
        }

        switch state {
        case .notConnected, .notReachable:
            // A deliberate disconnect must not reconnect when the radio returns.
            return
        case .connected, .connecting, .waitingReconnection:
            reconnectionScheduler.cancel()
            pingScheduler.cancel()
            cancelPendingGuardedRequests()
            let cancelled = resetInProgress()
            connection.forceDisconnect()
            changeState(.notReachable)
            notify(requests: cancelled, error: JSONRPCEngineError.remoteCancelled)
        }
    }
}

extension WebSocketEngine: SchedulerDelegate {
    public func didTrigger(scheduler: SchedulerProtocol) {
        mutex.lock()

        if scheduler === pingScheduler {
            sendPing()
            schedulePingIfNeeded()
        } else if scheduler === reconnectionScheduler {
            handleReconnection(scheduler: scheduler)
        }

        mutex.unlock()
    }

    private func handleReconnection(scheduler _: SchedulerProtocol) {
        logger?.debug("Did trigger reconnection scheduler")

        if case let .waitingReconnection(attempt) = state {
            startConnecting(attempt)
        }
    }
}
