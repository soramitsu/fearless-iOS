import Foundation
import Web3

enum EthereumTransferProbeError: Error, Equatable {
    case rpc(String)
    case closed
    case unexpectedMethod(String)
}

final class EthereumTransferProvider: Web3BidirectionalProvider {
    struct Request {
        let method: String
        let params: [Any]
    }

    private let lock = NSLock()
    private var recorded: [Request] = []
    private var subscriptionRequests: [Request] = []
    private var responses: [String: Result<Any, Error>] = [
        "eth_gasPrice": .success("0x64"),
        "eth_maxPriorityFeePerGas": .success("0x3"),
        "eth_estimateGas": .success("0x5208"),
        "eth_getTransactionCount": .success("0x7"),
        "eth_sendRawTransaction": .success("0x" + String(repeating: "ab", count: 32))
    ]
    private var heldMethod: String?
    private var onHeld: (() -> Void)?
    private var held: [(Result<Any, Error>) -> Void] = []
    private var events: [String: (Result<Any, Error>) -> Void] = [:]
    private var acknowledgements: [() -> Void] = []
    private var subscriptionCount = 0
    private var unsubscribeIds: [String] = []
    private var closed = false
    var holdAcknowledgement = false
    var unsubscribeSucceeds = true

    var requests: [Request] {
        lock.withLock { recorded }
    }

    var unsubscribed: [String] {
        lock.withLock { unsubscribeIds }
    }

    var subscriptions: [Request] {
        lock.withLock { subscriptionRequests }
    }

    func reply(_ method: String, with result: Result<Any, Error>) {
        lock.withLock { responses[method] = result }
    }

    func holdNext(_ method: String, onHeld: @escaping () -> Void) {
        lock.withLock {
            heldMethod = method
            self.onHeld = onHeld
        }
    }

    func send<Params, Result>(
        request: RPCRequest<Params>,
        response: @escaping Web3ResponseCompletion<Result>
    ) {
        let complete: (Swift.Result<Any, Error>) -> Void = { result in
            switch result {
            case let .success(value):
                do {
                    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
                    try response(Web3Response(status: .success(JSONDecoder().decode(Result.self, from: data))))
                } catch {
                    response(Web3Response(error: error))
                }
            case let .failure(error):
                response(Web3Response(error: error))
            }
        }
        do {
            let encoded = try JSONEncoder().encode(request)
            let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            let params = object?["params"] as? [Any] ?? []
            let action: (() -> Void) = lock.withLock {
                recorded.append(Request(method: request.method, params: params))
                if closed {
                    return { complete(.failure(EthereumTransferProbeError.closed)) }
                }
                if heldMethod == request.method {
                    heldMethod = nil
                    held.append(complete)
                    let signal = onHeld
                    onHeld = nil
                    return { signal?() }
                }
                let result = responses[request.method] ??
                    .failure(EthereumTransferProbeError.unexpectedMethod(request.method))
                return { complete(result) }
            }
            action()
        } catch {
            complete(.failure(error))
        }
    }

    func subscribe<Params, Result>(
        request: RPCRequest<Params>,
        response: @escaping Web3ResponseCompletion<String>,
        onEvent: @escaping Web3ResponseCompletion<Result>
    ) {
        do {
            let encoded = try JSONEncoder().encode(request)
            let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            let params = object?["params"] as? [Any] ?? []
            lock.withLock { subscriptionRequests.append(Request(method: request.method, params: params)) }
        } catch {
            response(Web3Response(error: error))
            return
        }
        let event: (Swift.Result<Any, Error>) -> Void = { value in
            switch value {
            case let .success(object):
                do {
                    let data = try JSONSerialization.data(withJSONObject: object)
                    try onEvent(Web3Response(status: .success(JSONDecoder().decode(Result.self, from: data))))
                } catch { onEvent(Web3Response(error: error)) }
            case let .failure(error):
                onEvent(Web3Response(error: error))
            }
        }
        let action: (() -> Void) = lock.withLock {
            guard !closed else { return { response(Web3Response(error: EthereumTransferProbeError.closed)) } }
            subscriptionCount += 1
            let identifier = "subscription-\(subscriptionCount)"
            events[identifier] = event
            let ack = { response(Web3Response(status: .success(identifier))) }
            if holdAcknowledgement {
                acknowledgements.append(ack)
                return {}
            }
            return ack
        }
        action()
    }

    func unsubscribe(subscriptionId: String, completion: @escaping (Bool) -> Void) {
        let success = lock.withLock {
            unsubscribeIds.append(subscriptionId)
            return unsubscribeSucceeds
        }
        // Keep the callback so tests can model an already queued event after cancellation.
        completion(success)
    }

    func releaseHeld(_ result: Result<Any, Error>) {
        let callbacks = lock.withLock {
            if let method = heldMethod {
                responses[method] = result
                heldMethod = nil
                onHeld = nil
            }
            let callbacks = held
            held.removeAll()
            return callbacks
        }
        callbacks.forEach { $0(result) }
    }

    func acknowledge() {
        let callbacks = lock.withLock {
            let result = acknowledgements
            acknowledgements.removeAll()
            return result
        }
        callbacks.forEach { $0() }
    }

    func emit(_ value: Result<Any, Error>, id: String = "subscription-1") {
        lock.withLock { events[id] }?(value)
    }

    func close() {
        lock.withLock {
            closed = true
            heldMethod = nil
            onHeld = nil
            events.removeAll()
            acknowledgements.removeAll()
        }
        releaseHeld(.failure(EthereumTransferProbeError.closed))
    }
}

final class EthereumTransferHTTPProvider: Web3Provider {
    let probe: EthereumTransferProvider

    init(probe: EthereumTransferProvider) {
        self.probe = probe
    }

    func send<Params, Result>(request: RPCRequest<Params>, response: @escaping Web3ResponseCompletion<Result>) {
        probe.send(request: request, response: response)
    }
}
