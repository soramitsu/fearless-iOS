import Foundation
import XCTest
@testable import fearless

final class RemoteContractCompletion {
    let received = XCTestExpectation(description: "Public subscription completion delivered")
    private let lock = NSLock()
    private var recorded: [Result<Void, Error>] = []
    private var mainThreads: [Bool] = []
    var outcomes: [String] {
        lock.lock(); defer { lock.unlock() }
        return recorded.map { if case .success = $0 { return "success" }; return "failure" }
    }

    var deliveredOnMain: [Bool] { lock.lock(); defer { lock.unlock() }; return mainThreads }
    func receive(_ result: Result<Void, Error>) {
        lock.lock(); recorded.append(result); mainThreads.append(Thread.isMainThread); lock.unlock()
        received.fulfill()
    }
}
