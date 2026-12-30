import Foundation

final class RewardPrefixGate {
    private let lock = NSLock()
    private var released = false
    private var continuations: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if released {
                lock.unlock(); continuation.resume()
            } else {
                continuations.append(continuation); lock.unlock()
            }
        }
    }

    func release() {
        lock.lock(); released = true
        let pending = continuations; continuations = []; lock.unlock()
        pending.forEach { $0.resume() }
    }
}
