@testable import fearless
import Security
import SoraKeystore
import XCTest

/// Wrong-PIN delays: the schedule, the persisted count, clock changes and the Keychain item.
final class PinAttemptLimiterTests: XCTestCase {
    /// Records every Keychain write and delete so a test can show what the limiter touched.
    private final class RecordingKeystore: KeystoreProtocol {
        private(set) var values: [String: Data]
        private(set) var writes: [String] = []
        private(set) var deletes: [String] = []

        init(values: [String: Data] = [:]) {
            self.values = values
        }

        func addKey(_ key: Data, with identifier: String) throws {
            guard values[identifier] == nil else { throw KeystoreError.duplicatedItem }
            writes.append(identifier)
            values[identifier] = key
        }

        func updateKey(_ key: Data, with identifier: String) throws {
            guard values[identifier] != nil else { throw KeystoreError.noKeyFound }
            writes.append(identifier)
            values[identifier] = key
        }

        func fetchKey(for identifier: String) throws -> Data {
            guard let value = values[identifier] else { throw KeystoreError.noKeyFound }
            return value
        }

        func checkKey(for identifier: String) throws -> Bool {
            values[identifier] != nil
        }

        func deleteKey(for identifier: String) throws {
            deletes.append(identifier)
            values[identifier] = nil
        }
    }

    /// Wall clock and time since boot, moved by the test.
    private final class Clock {
        var wall: TimeInterval = 1_800_000_000
        var boot: TimeInterval = 50000

        /// Holds this object strongly, so a limiter can outlive the test's reference to it.
        var clock: PinAttemptClock {
            PinAttemptClock(wallClock: { self.wall }, sinceBoot: { self.boot })
        }

        /// Real time passes: both clocks move together.
        func pass(_ seconds: TimeInterval) {
            wall += seconds
            boot += seconds
        }

        /// The device restarts: time since boot starts again.
        func restart(after seconds: TimeInterval, uptime: TimeInterval) {
            wall += seconds
            boot = uptime
        }
    }

    private static let year: TimeInterval = 365 * 24 * 60 * 60
    private let pin = Data("123456".utf8)
    private let tag = KeystoreTag.pincodeAttempts.rawValue

    private func storedRecord(in keystore: RecordingKeystore) throws -> PinAttemptRecord {
        try JSONDecoder().decode(PinAttemptRecord.self, from: XCTUnwrap(keystore.values[tag]))
    }

    private func makeLimiter(failures: Int, keystore: RecordingKeystore = RecordingKeystore(), clock: Clock) -> PinAttemptLimiter {
        let limiter = PinAttemptLimiter(keystore: keystore, clock: clock.clock)
        for _ in 0 ..< failures {
            limiter.registerFailure()
        }
        return limiter
    }

    func testScheduleAllowsFiveAttemptsThenDoublesFromThirtySecondsUpToFiveMinutes() {
        let expected: [TimeInterval] = [0, 0, 0, 0, 0, 30, 60, 120, 240, 300, 300, 300]
        XCTAssertEqual((0 ..< expected.count).map(PinAttemptLimiter.delay(afterFailures:)), expected)
        XCTAssertEqual(PinAttemptLimiter.delay(afterFailures: -3), 0)
        XCTAssertEqual(PinAttemptLimiter.delay(afterFailures: 10000), PinAttemptLimiter.maximumDelay)
        XCTAssertEqual(PinAttemptLimiter.delay(afterFailures: .max), PinAttemptLimiter.maximumDelay)
        XCTAssertEqual(PinAttemptLimiter.maximumDelay, 300)
    }

    func testEveryWrongPinIsCountedAndTheFifthStartsTheDelay() throws {
        let keystore = RecordingKeystore(values: [KeystoreTag.pincode.rawValue: pin])
        let clock = Clock()
        let limiter = PinAttemptLimiter(keystore: keystore, clock: clock.clock)
        for attempt in 1 ... 4 {
            XCTAssertEqual(limiter.registerFailure(), 0, "attempt \(attempt)")
            XCTAssertEqual(limiter.remainingDelay(), 0, "attempt \(attempt)")
        }
        XCTAssertEqual(limiter.registerFailure(), 30)
        XCTAssertEqual(limiter.remainingDelay(), 30)
        clock.pass(29)
        XCTAssertEqual(limiter.remainingDelay(), 1, accuracy: 0.001)
        clock.pass(1)
        XCTAssertEqual(limiter.remainingDelay(), 0)
        XCTAssertEqual(limiter.registerFailure(), 60)
        clock.pass(60)
        XCTAssertEqual(limiter.registerFailure(), 120)
        XCTAssertEqual(try storedRecord(in: keystore).failures, 7)
        XCTAssertEqual(keystore.values[KeystoreTag.pincode.rawValue], pin)
    }

    func testCountAndDelaySurviveAnAppRestart() {
        let keystore = RecordingKeystore()
        let clock = Clock()
        let first = makeLimiter(failures: 6, keystore: keystore, clock: clock)
        XCTAssertEqual(first.remainingDelay(), 60)
        clock.pass(15)
        // A relaunched app reads the same Keychain item; time since boot keeps running across launches.
        let relaunched = PinAttemptLimiter(keystore: keystore, clock: clock.clock)
        XCTAssertEqual(relaunched.remainingDelay(), 45)
        clock.pass(45)
        XCTAssertEqual(relaunched.remainingDelay(), 0)
        XCTAssertEqual(relaunched.registerFailure(), 120, "A restart does not grant fresh attempts")
    }

    func testWallClockChangesWhileTheDeviceStaysOnNeitherShortenNorExtendTheDelay() {
        let clock = Clock()
        let limiter = makeLimiter(failures: 9, clock: clock)
        XCTAssertEqual(limiter.remainingDelay(), 300)
        clock.wall += Self.year
        XCTAssertEqual(limiter.remainingDelay(), 300, "Setting the clock forward does not end the delay")
        clock.wall -= 10 * Self.year
        XCTAssertEqual(limiter.remainingDelay(), 300, "Setting the clock back does not extend the delay")
        clock.boot += 120
        XCTAssertEqual(limiter.remainingDelay(), 180)
        clock.boot += 180
        XCTAssertEqual(limiter.remainingDelay(), 0)
    }

    func testRestartWithTheClockSetBackStillEndsTheDelayInRealTime() {
        let clock = Clock()
        let limiter = makeLimiter(failures: 9, clock: clock)
        clock.restart(after: 20, uptime: 20)
        clock.wall -= 10 * Self.year
        XCTAssertEqual(limiter.remainingDelay(), 280, accuracy: 0.001, "The time since boot has certainly passed")
        clock.pass(280)
        XCTAssertEqual(limiter.remainingDelay(), 0)
    }

    func testRestartUsesTheWallClockOnlyWhenItAgreesWithTheRestart() {
        let ahead = Clock()
        let aheadLimiter = makeLimiter(failures: 9, clock: ahead)
        ahead.restart(after: 600, uptime: 60)
        XCTAssertEqual(aheadLimiter.remainingDelay(), 0, "Ten minutes on the wall clock and a restart since")

        let behind = Clock()
        let behindLimiter = makeLimiter(failures: 9, clock: behind)
        behind.restart(after: 5, uptime: 100)
        XCTAssertEqual(behindLimiter.remainingDelay(), 200, accuracy: 0.001, "The wall clock cannot show less than the time since boot")
    }

    func testRestartCarriesTheRemainingDelayOverToTheNewBoot() throws {
        let keystore = RecordingKeystore()
        let clock = Clock()
        let limiter = makeLimiter(failures: 9, keystore: keystore, clock: clock)
        clock.restart(after: 40, uptime: 40)
        XCTAssertEqual(limiter.remainingDelay(), 260, accuracy: 0.001)
        XCTAssertEqual(try storedRecord(in: keystore).failures, 9, "Carrying the delay over keeps the count")
        clock.pass(60)
        XCTAssertEqual(limiter.remainingDelay(), 200, accuracy: 0.001)
        let relaunched = PinAttemptLimiter(keystore: keystore, clock: clock.clock)
        XCTAssertEqual(relaunched.remainingDelay(), 200, accuracy: 0.001)
        XCTAssertTrue(keystore.deletes.isEmpty)
    }

    func testDelayEndedByARestartDoesNotComeBackLater() {
        let clock = Clock()
        let limiter = makeLimiter(failures: 9, clock: clock)
        // The new boot has run almost as long as the old one had when the delay started.
        clock.restart(after: 3600, uptime: 49999)
        XCTAssertEqual(limiter.remainingDelay(), 0)
        for _ in 0 ..< 4 {
            clock.pass(1)
            XCTAssertEqual(limiter.remainingDelay(), 0, "Passing the old time since boot does not restart the delay")
        }
    }

    func testNoClockChangeCanCauseALongOrPermanentLockout() {
        let jumps: [TimeInterval] = [-10 * Self.year, -86400, -3600, -1, 0, 1, 3600, 86400, 10 * Self.year]
        let restarts: [TimeInterval?] = [nil, 0, 1, 299, 301, 49999, 50100, 86400]
        for jump in jumps {
            for uptime in restarts {
                let clock = Clock()
                let limiter = makeLimiter(failures: 40, clock: clock)
                if let uptime { clock.restart(after: 0, uptime: uptime) }
                clock.wall += jump
                let context = "jump \(jump), restart uptime \(String(describing: uptime))"
                let remaining = limiter.remainingDelay()
                XCTAssertGreaterThanOrEqual(remaining, 0, context)
                XCTAssertLessThanOrEqual(remaining, PinAttemptLimiter.maximumDelay, context)
                clock.pass(PinAttemptLimiter.maximumDelay)
                XCTAssertEqual(limiter.remainingDelay(), 0, context)
            }
        }
    }

    func testSuccessWritesAZeroCountAndDeletesNothing() throws {
        let keystore = RecordingKeystore(values: [KeystoreTag.pincode.rawValue: pin])
        let clock = Clock()
        let limiter = makeLimiter(failures: 7, keystore: keystore, clock: clock)
        XCTAssertEqual(limiter.remainingDelay(), 120)
        // Biometrics can succeed while a delay is running.
        limiter.registerSuccess()
        XCTAssertEqual(limiter.remainingDelay(), 0)
        XCTAssertEqual(try storedRecord(in: keystore).failures, 0)
        XCTAssertEqual(limiter.registerFailure(), 0, "After a success the next typo is not delayed")
        XCTAssertTrue(keystore.deletes.isEmpty)
        XCTAssertEqual(Set(keystore.writes), [tag])
        XCTAssertEqual(keystore.values[KeystoreTag.pincode.rawValue], pin)
    }

    func testUpgradeWithoutACounterItemStartsWithoutDelayAndLeavesThePinItemAlone() throws {
        // An install upgraded from a release without the limiter has the PIN item only.
        let keystore = RecordingKeystore(values: [KeystoreTag.pincode.rawValue: pin])
        let limiter = PinAttemptLimiter(keystore: keystore, clock: Clock().clock)
        XCTAssertEqual(limiter.remainingDelay(), 0)
        limiter.registerSuccess()
        XCTAssertTrue(keystore.writes.isEmpty, "A success with nothing counted writes nothing")
        XCTAssertEqual(limiter.registerFailure(), 0)
        XCTAssertEqual(try storedRecord(in: keystore).failures, 1)
        XCTAssertEqual(keystore.writes, [tag])
        XCTAssertTrue(keystore.deletes.isEmpty)
        let counter = try XCTUnwrap(keystore.values[tag])
        XCTAssertEqual(keystore.values, [KeystoreTag.pincode.rawValue: pin, tag: counter])
    }

    func testUnreadableCounterDoesNotDelayAndIsReplacedByTheNextCount() throws {
        let keystore = RecordingKeystore(values: [tag: Data("not a record".utf8)])
        let limiter = PinAttemptLimiter(keystore: keystore, clock: Clock().clock)
        XCTAssertEqual(limiter.remainingDelay(), 0)
        limiter.registerFailure()
        XCTAssertEqual(try storedRecord(in: keystore).failures, 1)
        XCTAssertTrue(keystore.deletes.isEmpty)
    }

    func testCounterIsAThisDeviceOnlyKeychainItemApartFromWalletMaterial() throws {
        XCTAssertEqual(KeystoreTag.pincodeAttempts.rawValue, "pincode-attempts", "The stored identifier must not change")
        XCTAssertFalse(EmergencyWalletMaterialReader.isWalletTag(KeystoreTag.pincodeAttempts.rawValue))
        let keychain = Keychain()
        let testTag = "public-pin-attempts-test-" + UUID().uuidString
        defer { try? keychain.deleteKeyIfExists(for: testTag) }
        PinAttemptLimiter(keystore: keychain, tag: testTag, clock: Clock().clock).registerFailure()
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(testTag.utf8),
            kSecReturnAttributes as String: true
        ]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(
            attributes[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
        // The app after a restart reads the same item and keeps counting.
        XCTAssertEqual(PinAttemptLimiter(keystore: keychain, tag: testTag, clock: Clock().clock).registerFailure(), 0)
        let stored = try JSONDecoder().decode(PinAttemptRecord.self, from: keychain.fetchKey(for: testTag))
        XCTAssertEqual(stored.failures, 2)
    }
}
