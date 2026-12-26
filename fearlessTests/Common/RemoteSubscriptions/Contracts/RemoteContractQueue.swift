import Foundation
import RobinHood
import XCTest
@testable import fearless

final class RemoteContractBatch {
    let count: Int
    let finished = XCTestExpectation(description: "Production operation completion callback returned")
    init(count: Int) { self.count = count }
}

private final class RemoteContractWeakOperation {
    weak var value: Operation?
    init(_ value: Operation) { self.value = value }
}

final class RemoteContractCompletionGate {
    let reached = XCTestExpectation(description: "Operation reached its held initialization completion")
    private let signal = DispatchSemaphore(value: 0)

    func wait() {
        reached.fulfill()
        signal.wait()
    }

    func release() { signal.signal() }
}

final class RemoteContractQueue: OperationQueue, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [RemoteContractBatch] = []
    private var observed: [RemoteContractWeakOperation] = []
    private var onEnqueued: ((RemoteContractBatch) -> Void)?
    private let completions = DispatchGroup()
    private var nextCompletionGate: RemoteContractCompletionGate?

    var batches: [RemoteContractBatch] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func observeNextBatch(_ callback: @escaping (RemoteContractBatch) -> Void) {
        lock.lock()
        onEnqueued = callback
        lock.unlock()
    }

    func holdNextCompletion() -> RemoteContractCompletionGate {
        let gate = RemoteContractCompletionGate()
        lock.lock()
        nextCompletionGate = gate
        lock.unlock()
        return gate
    }

    override func addOperations(_ operations: [Operation], waitUntilFinished wait: Bool) {
        guard let finalOperation = operations.last else {
            super.addOperations(operations, waitUntilFinished: wait)
            return
        }
        let batch = RemoteContractBatch(count: operations.count)
        lock.lock()
        let gate = nextCompletionGate
        nextCompletionGate = nil
        lock.unlock()
        let completion = finalOperation.completionBlock
        completions.enter()
        finalOperation.completionBlock = { [completions] in
            gate?.wait()
            completion?()
            batch.finished.fulfill()
            completions.leave()
        }
        lock.lock()
        recorded.append(batch)
        observed.append(RemoteContractWeakOperation(finalOperation))
        let callback = onEnqueued
        lock.unlock()
        callback?(batch)
        super.addOperations(operations, waitUntilFinished: wait)
    }

    func close() async {
        cancelAllOperations()
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                self.waitUntilAllOperationsAreFinished()
                let result = self.completions.wait(timeout: .now() + 3)
                XCTAssertEqual(result, .success)
                self.lock.lock()
                let remaining = self.observed.compactMap { $0.value }
                self.onEnqueued = nil
                self.lock.unlock()
                // Release self-capturing production completion blocks only after test assertions and completion.
                remaining.forEach { $0.completionBlock = nil }
                continuation.resume()
            }
        }
    }
}

final class RemoteContractLogger: LoggerProtocol {
    private let lock = NSLock()
    private var recordedErrors: [String] = []
    private var recordedWarnings: [String] = []
    var onError: (() -> Void)?
    var errors: [String] { lock.lock(); defer { lock.unlock() }; return recordedErrors }
    var warnings: [String] { lock.lock(); defer { lock.unlock() }; return recordedWarnings }
    func error(message: String, file _: String, function _: String, line _: Int) {
        lock.lock()
        recordedErrors.append(message)
        let callback = onError
        lock.unlock()
        callback?()
    }

    func warning(message: String, file _: String, function _: String, line _: Int) {
        lock.lock(); recordedWarnings.append(message); lock.unlock()
    }

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func customError(error: Error, file: String, function: String, line: Int) {
        self.error(message: "\(error)", file: file, function: function, line: line)
    }
}
