import Foundation
import SoraKeystore

/// The two clocks a PIN delay is measured with.
struct PinAttemptClock {
    /// Seconds since 1970. The user can change it.
    let wallClock: () -> TimeInterval
    /// Seconds since the device started, sleep included. The user cannot change it; it restarts from zero at boot.
    let sinceBoot: () -> TimeInterval

    static let system = PinAttemptClock(
        wallClock: { Date().timeIntervalSince1970 },
        sinceBoot: { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
    )
}

/// Consecutive wrong PINs and when the latest one was counted.
struct PinAttemptRecord: Codable, Equatable {
    let failures: Int
    let wallClock: TimeInterval
    let sinceBoot: TimeInterval
}

/// Wrong-PIN delays shared by every screen that checks the PIN: five attempts
/// without a delay, then a wait that starts at 30 seconds and doubles up to
/// five minutes. The count lives in its own Keychain item, written through
/// SoraKeystore (when unlocked, this device only), so it survives restarts.
/// The limiter never reads or changes the PIN item and never deletes anything:
/// a success writes a zero count.
final class PinAttemptLimiter {
    static let shared = PinAttemptLimiter(keystore: Keychain())

    static let attemptsWithoutDelay = 5
    static let firstDelay: TimeInterval = 30
    static let maximumDelay: TimeInterval = 5 * 60

    private let keystore: KeystoreProtocol
    private let tag: String
    private let clock: PinAttemptClock
    private let lock = NSLock()

    init(
        keystore: KeystoreProtocol,
        tag: String = KeystoreTag.pincodeAttempts.rawValue,
        clock: PinAttemptClock = .system
    ) {
        self.keystore = keystore
        self.tag = tag
        self.clock = clock
    }

    /// Seconds until the PIN may be checked again; zero when it may be checked now.
    func remainingDelay() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard let record = load() else { return 0 }
        let wallClock = clock.wallClock()
        let sinceBoot = clock.sinceBoot()
        let remaining = Self.remainingDelay(for: record, wallClock: wallClock, sinceBoot: sinceBoot)
        let scheduled = Self.delay(afterFailures: record.failures)
        if sinceBoot < record.sinceBoot, scheduled > 0 {
            // First look since a restart: move the record onto this boot's clock, so the delay
            // keeps counting down and cannot come back once this boot's time passes the old value.
            let elapsed = scheduled - remaining
            save(PinAttemptRecord(
                failures: record.failures,
                wallClock: wallClock - elapsed,
                sinceBoot: sinceBoot - elapsed
            ))
        }
        return remaining
    }

    /// Counts a PIN that was checked and did not match. Returns the delay before the next check.
    @discardableResult
    func registerFailure() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        let previous = load()?.failures ?? 0
        let failures = previous < Int.max ? max(previous, 0) + 1 : previous
        save(PinAttemptRecord(failures: failures, wallClock: clock.wallClock(), sinceBoot: clock.sinceBoot()))
        return Self.delay(afterFailures: failures)
    }

    /// Clears the count once the PIN or biometrics authenticated, or a new PIN was saved.
    func registerSuccess() {
        lock.lock()
        defer { lock.unlock() }
        guard let record = load(), record.failures != 0 else { return }
        save(PinAttemptRecord(failures: 0, wallClock: clock.wallClock(), sinceBoot: clock.sinceBoot()))
    }

    static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures >= attemptsWithoutDelay else { return 0 }
        let doublings = min(failures - attemptsWithoutDelay, 16)
        return min(firstDelay * pow(2, Double(doublings)), maximumDelay)
    }

    /// Time since boot is the reference: the user cannot move it, so a changed
    /// wall clock neither shortens nor extends a delay while the device stays on.
    /// After a restart that clock starts again from zero. The time since boot has
    /// then certainly passed, and a wall clock that agrees may show more. The
    /// result never exceeds the scheduled delay and keeps counting down in real
    /// time, so no clock change can cause a long or permanent lockout. A restart
    /// that is noticed only after this boot's time passed the recorded value
    /// counts as the same boot, which can only lengthen the wait, never beyond
    /// the scheduled delay.
    static func remainingDelay(
        for record: PinAttemptRecord,
        wallClock: TimeInterval,
        sinceBoot: TimeInterval
    ) -> TimeInterval {
        let scheduled = delay(afterFailures: record.failures)
        guard scheduled > 0 else { return 0 }
        let elapsed: TimeInterval
        if sinceBoot >= record.sinceBoot {
            elapsed = sinceBoot - record.sinceBoot
        } else {
            elapsed = max(sinceBoot, wallClock - record.wallClock)
        }
        guard elapsed.isFinite else { return 0 }
        return min(scheduled, max(0, scheduled - elapsed))
    }

    private func load() -> PinAttemptRecord? {
        guard let data = try? keystore.fetchKey(for: tag) else { return nil }
        return try? JSONDecoder().decode(PinAttemptRecord.self, from: data)
    }

    private func save(_ record: PinAttemptRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? keystore.saveKey(data, with: tag)
    }
}
