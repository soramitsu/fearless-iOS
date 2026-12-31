import Foundation

/// Every access takes a short lock and finishes on the calling thread. Writes were once queued as
/// barrier blocks, which need a free pool thread to run. Reads made from Swift tasks could hold all
/// of those threads while they waited for that very write, and the app froze at launch.
final class SafeArray<T>: Collection {
    private var array: [T]
    private let lock = NSLock()

    var startIndex: Array<T>.Index {
        locked { array.startIndex }
    }

    var endIndex: Array<T>.Index {
        locked { array.endIndex }
    }

    init(array: [T] = [T]()) {
        self.array = array
    }

    /// Search one captured array without holding its lock while evaluating a
    /// caller's predicate. Collection's default iteration locks each index
    /// separately and is unsafe when a concurrent writer removes an element.
    func first(where predicate: (Element) throws -> Bool) rethrows -> Element? {
        let snapshot = locked { array }
        return try snapshot.first(where: predicate)
    }

    func replace(array newArray: [T]) {
        locked { array = newArray }
    }

    func append(_ newElement: T) {
        locked { array.append(newElement) }
    }

    func index(after position: Int) -> Int {
        locked { array.index(after: position) }
    }

    /// The predicate runs under the lock, so it must not use this array.
    func remove(where predicate: (Element) -> Bool) {
        locked { array.removeAll(where: predicate) }
    }

    subscript(position: Int) -> T {
        locked { array[position] }
    }

    private func locked<Result>(_ access: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return access()
    }
}
