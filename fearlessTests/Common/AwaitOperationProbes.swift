import Foundation
import XCTest
@testable import fearless

enum AwaitOperationProbeError: Error, Equatable { case unavailable }

final class AwaitOperationGate {
    let entered = XCTestExpectation(description: "Async closure entered")
    let returned = XCTestExpectation(description: "Async closure returned")
    let cancelled = XCTestExpectation(description: "Async closure received cancellation")
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Int, Error>] = []
    private var outcome: Swift.Result<Int, Error>?
    private var callCount = 0
    private var cancellationCount = 0
    let cooperative: Bool

    init(cooperative: Bool = false) {
        self.cooperative = cooperative
    }

    var calls: Int {
        lock.withLock { callCount }
    }

    var cancellations: Int {
        lock.withLock { cancellationCount }
    }

    func run() async throws -> Int {
        defer { returned.fulfill() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let existing = lock.withLock { () -> Swift.Result<Int, Error>? in
                    callCount += 1
                    if outcome == nil {
                        continuations.append(continuation)
                    }
                    return outcome
                }
                entered.fulfill()
                if let existing {
                    continuation.resume(with: existing)
                }
            }
        } onCancel: { [self] in
            lock.withLock { cancellationCount += 1 }
            cancelled.fulfill()
            if cooperative {
                resolve(.failure(CancellationError()))
            }
        }
    }

    func resolve(_ outcome: Swift.Result<Int, Error>) {
        let pending = lock.withLock { () -> [CheckedContinuation<Int, Error>] in
            guard self.outcome == nil else { return [] }
            self.outcome = outcome
            let pending = continuations
            continuations = []
            return pending
        }
        pending.forEach { $0.resume(with: outcome) }
    }
}

final class AwaitOperationCount {
    private let lock = NSLock()
    private var storedValue = 0
    var value: Int {
        lock.withLock { storedValue }
    }

    func increment() {
        lock.withLock { storedValue += 1 }
    }
}

final class AwaitOperationFixture {
    let gate: AwaitOperationGate
    let operation: AwaitOperation<Int>
    let queue = OperationQueue()
    let completed = XCTestExpectation(description: "Operation completed")
    let completions = AwaitOperationCount()
    private var drained = false

    init(cooperative: Bool = false) {
        let gate = AwaitOperationGate(cooperative: cooperative)
        self.gate = gate
        operation = AwaitOperation { try await gate.run() }
        completed.assertForOverFulfill = true
        operation.completionBlock = { [completed, completions] in
            completions.increment()
            completed.fulfill()
        }
    }

    func start(file: StaticString = #filePath, line: UInt = #line) {
        queue.addOperation(operation)
        XCTAssertEqual(XCTWaiter.wait(for: [gate.entered], timeout: 2), .completed, file: file, line: line)
    }

    func waitForCompletion(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed, file: file, line: line)
    }

    func finishAction(_ outcome: Swift.Result<Int, Error>, file: StaticString = #filePath, line: UInt = #line) {
        gate.resolve(outcome)
        drain(file: file, line: line)
    }

    func stop(file: StaticString = #filePath, line: UInt = #line) {
        operation.cancel()
        finishAction(.failure(CancellationError()), file: file, line: line)
    }

    private func drain(file: StaticString, line: UInt) {
        if gate.calls > 0, !drained {
            drained = true
            XCTAssertEqual(XCTWaiter.wait(for: [gate.returned], timeout: 2), .completed, file: file, line: line)
        }
    }
}
