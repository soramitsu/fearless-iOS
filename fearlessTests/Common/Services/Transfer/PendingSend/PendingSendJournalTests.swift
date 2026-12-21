import XCTest
@testable import fearless

final class PendingSendJournalTests: XCTestCase {
    private let suiteName = "PendingSendJournalTests"
    private var defaults: UserDefaults!
    private var journal: PendingSendJournal<EvmPendingSendRecord>!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        journal = PendingSendJournal(key: "test.journal", userDefaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func record(_ byte: String, nonce: UInt64 = 7) -> EvmPendingSendRecord {
        EvmPendingSendRecord(
            hash: "0x" + String(repeating: byte, count: 32),
            nonce: nonce,
            intent: EvmSendIntent(to: "0x" + String(repeating: "22", count: 20), value: "1", data: "0x"),
            recordedAt: now,
            earlierHashes: []
        )
    }

    func testSavedRecordIsReadBackPerScopeAndSurvivesANewInstance() throws {
        try journal.save(record("ab"), for: "evm:1:0xaa", now: now)
        try journal.save(record("cd"), for: "evm:1:0xbb", now: now)

        let reopened = PendingSendJournal<EvmPendingSendRecord>(key: "test.journal", userDefaults: defaults)
        XCTAssertEqual(try reopened.record(for: "evm:1:0xaa", now: now), record("ab"))
        XCTAssertEqual(try reopened.record(for: "evm:1:0xbb", now: now), record("cd"))
        XCTAssertNil(try reopened.record(for: "evm:2:0xaa", now: now))

        reopened.removeAll(now: now) { $0.hash == record("ab").hash }
        XCTAssertNil(try reopened.record(for: "evm:1:0xaa", now: now))
        XCTAssertEqual(try reopened.record(for: "evm:1:0xbb", now: now), record("cd"))
    }

    func testRemoveLeavesANewerRecordOfTheScope() throws {
        try journal.save(record("ab"), for: "scope", now: now)
        try journal.save(record("cd", nonce: 8), for: "scope", now: now)

        journal.remove(scope: "scope", now: now) { $0 == self.record("ab") }
        XCTAssertEqual(try journal.record(for: "scope", now: now), record("cd", nonce: 8))

        journal.remove(scope: "scope", now: now)
        XCTAssertNil(try journal.record(for: "scope", now: now))
        XCTAssertNil(defaults.data(forKey: "test.journal"), "An empty journal leaves no key")
    }

    func testUnreadableJournalRefusesEverySendForOneWindow() throws {
        defaults.set(Data("not json".utf8), forKey: "test.journal")

        XCTAssertThrowsError(try journal.record(for: "scope", now: now)) {
            XCTAssertEqual($0 as? PendingSendError, .priorSendCheckFailed)
        }
        XCTAssertThrowsError(try journal.save(record("ab"), for: "scope", now: now.addingTimeInterval(60))) {
            XCTAssertEqual($0 as? PendingSendError, .priorSendCheckFailed)
        }

        let afterWindow = now.addingTimeInterval(PendingSendJournal<EvmPendingSendRecord>.unreadableWindow)
        XCTAssertNil(try journal.record(for: "scope", now: afterWindow))
        try journal.save(record("ab"), for: "scope", now: afterWindow)
        XCTAssertEqual(try journal.record(for: "scope", now: afterWindow), record("ab"))
    }

    func testEvmScopeUsesTheDecimalChainAndTheLowercasedSender() {
        XCTAssertEqual(PendingSendJournals.evmScope(chainId: "0x1", sender: "0xABCD"), "evm:1:0xabcd")
        XCTAssertEqual(PendingSendJournals.evmScope(chainId: "137", sender: "abcd"), "evm:137:0xabcd")
    }
}
