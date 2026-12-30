import Foundation
import Web3

enum EthereumBalanceProbeError: Error, Equatable {
    case rpc(String)
    case closed
    case unexpectedMethod(String)
}

final class EthereumBalanceProvider: Web3Provider {
    struct Request {
        let method: String
        let params: [Any]
    }

    private let lock = NSLock()
    private var recorded: [Request] = []
    private var responses: [String: Result<Any, Error>] = [
        "eth_getBalance": .success("0x2a"),
        "eth_call": .success("0x" + String(repeating: "0", count: 62) + "2a")
    ]
    private var heldMethod: String?
    private var signal: (() -> Void)?
    private var held: [(Result<Any, Error>) -> Void] = []
    private var closed = false

    var requests: [Request] {
        lock.withLock { recorded }
    }

    func reply(_ method: String, with value: Result<Any, Error>) {
        lock.withLock { responses[method] = value }
    }

    func holdNext(_ method: String, signal: @escaping () -> Void) {
        lock.withLock {
            guard !closed else { return }
            heldMethod = method
            self.signal = signal
        }
    }

    func send<Params, Result>(request: RPCRequest<Params>, response: @escaping Web3ResponseCompletion<Result>) {
        let complete: (Swift.Result<Any, Error>) -> Void = { result in
            switch result {
            case let .success(value):
                do {
                    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
                    try response(Web3Response(status: .success(JSONDecoder().decode(Result.self, from: data))))
                } catch { response(Web3Response(error: error)) }
            case let .failure(error):
                response(Web3Response(error: error))
            }
        }
        do {
            let encoded = try JSONEncoder().encode(request)
            let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            let params = object?["params"] as? [Any] ?? []
            let action: () -> Void = lock.withLock {
                recorded.append(Request(method: request.method, params: params))
                guard !closed else { return { complete(.failure(EthereumBalanceProbeError.closed)) } }
                if heldMethod == request.method {
                    heldMethod = nil
                    held.append(complete)
                    let notify = signal
                    signal = nil
                    return { notify?() }
                }
                let result = responses[request.method] ??
                    .failure(EthereumBalanceProbeError.unexpectedMethod(request.method))
                return { complete(result) }
            }
            action()
        } catch { complete(.failure(error)) }
    }

    func releaseHeld(_ result: Result<Any, Error>, repetitions: Int = 1) {
        let callbacks = lock.withLock {
            if let method = heldMethod {
                responses[method] = result
                heldMethod = nil
                signal = nil
            }
            let result = held
            held.removeAll()
            return result
        }
        for _ in 0 ..< repetitions {
            callbacks.forEach { $0(result) }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            heldMethod = nil
            signal = nil
        }
        releaseHeld(.failure(EthereumBalanceProbeError.closed))
    }
}
