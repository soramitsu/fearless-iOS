import Foundation
import RobinHood
import SSFModels
@testable import fearless

final class AlchemyNftQueue: OperationQueue, @unchecked Sendable {
    private let lock = NSLock()
    private let completions = DispatchGroup()
    private var prepared: Set<ObjectIdentifier> = []
    private var admitted: [Operation] = []
    private var plans: [AlchemyNftRoute: [AlchemyNftReply]] = [:]
    private var captured: [AlchemyNftRequest] = []
    private var gates: [AlchemyNftGate] = []
    private var closed = false
    private var unexpected = 0
    var requests: [AlchemyNftRequest] {
        lock.withLock { captured }
    }

    var unexpectedCount: Int {
        lock.withLock { unexpected }
    }

    override init() {
        super.init()
        maxConcurrentOperationCount = 4
    }

    func respond(_ route: AlchemyNftRoute, with reply: AlchemyNftReply) {
        lock.withLock {
            plans[route, default: []].append(reply)
            if let gate = reply.gate {
                gates.append(gate)
            }
        }
    }

    override func addOperation(_ operation: Operation) {
        prepare(operation)
        super.addOperation(operation)
    }

    override func addOperations(_ operations: [Operation], waitUntilFinished wait: Bool) {
        operations.forEach(prepare)
        super.addOperations(operations, waitUntilFinished: wait)
    }

    private func prepare(_ operation: Operation) {
        let needsPreparation = lock.withLock { () -> Bool in
            guard prepared.insert(ObjectIdentifier(operation)).inserted else { return false }
            admitted.append(operation)
            completions.enter()
            let original = operation.completionBlock
            operation.completionBlock = { [completions] in
                original?()
                completions.leave()
            }
            if closed {
                operation.cancel()
            }
            return true
        }
        guard needsPreparation else { return }
        if let remote = operation as? NetworkOperation<AlchemyOwnedNftsResponse> {
            configure(remote)
        } else if let remote = operation as? NetworkOperation<AlchemyNftCollectionsResponse> {
            configure(remote)
        } else if let remote = operation as? NetworkOperation<AlchemyNftsResponse> {
            configure(remote)
        } else if let remote = operation as? NetworkOperation<AlchemyOwnersResponse?> {
            configure(remote)
        } else if !isLocal(operation) {
            lock.withLock { unexpected += 1 }
            operation.cancel()
        }
    }

    private func isLocal(_ operation: Operation) -> Bool {
        if operation is ClosureOperation<[ChainModel]> || operation is ClosureOperation<[NFT]?> ||
            operation is ClosureOperation<[NFTCollection]?> || operation is ClosureOperation<NFTBatch?> ||
            operation is ClosureOperation<[String]?> {
            return true
        }
        // Unsupported-chain wrappers are prefilled BaseOperation values.
        if let value = operation as? BaseOperation<[NFT]?> {
            return value.result != nil
        }
        if let value = operation as? BaseOperation<[NFTCollection]?> {
            return value.result != nil
        }
        if let value = operation as? BaseOperation<NFTBatch?> {
            return value.result != nil
        }
        if let value = operation as? BaseOperation<[String]?> {
            return value.result != nil
        }
        return false
    }

    private func configure<Value>(_ operation: NetworkOperation<Value>) {
        // Set failure before any other work: main() must never reach URLSession.
        operation.result = .failure(AlchemyNftProbeError.unexpectedIO)
        do {
            let request = try AlchemyNftRequest(operation.requestFactory.createRequest())
            let reply = lock.withLock { () -> AlchemyNftReply? in
                captured.append(request)
                guard !closed, var available = plans[request.route], !available.isEmpty else {
                    unexpected += 1
                    return nil
                }
                let reply = available.removeFirst()
                plans[request.route] = available
                return reply
            }
            guard let reply else { return }
            operation.configurationBlock = { [weak operation] in
                guard let operation else { return }
                if let gate = reply.gate, !gate.wait() {
                    operation.result = .failure(URLError(.cancelled))
                    return
                }
                let url = URL(string: "https://nft-fixture.invalid/response")!
                let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)
                operation.result = operation.resultFactory.createResult(
                    data: reply.body, response: response, error: reply.error
                )
            }
        } catch {
            operation.result = .failure(AlchemyNftProbeError.invalidRequest)
            lock.withLock { unexpected += 1 }
        }
    }

    func close() -> Bool {
        let state = lock.withLock { () -> ([Operation], [AlchemyNftGate]) in
            closed = true
            return (admitted, gates)
        }
        state.1.forEach { $0.close() }
        state.0.forEach { $0.cancel() }
        return completions.wait(timeout: .now() + 5) == .success && !state.1.contains { $0.timedOut }
    }
}
