import XCTest
@testable import fearless

/// Every branch of the decision taken before an EVM send, when an earlier send from the same account on the same
/// chain may still be mined.
final class EvmPendingSendGateTests: XCTestCase {
    private let recordedHash = "0x" + String(repeating: "ab", count: 32)
    private let earlier = "0x" + String(repeating: "cd", count: 32)
    private let intent = EvmSendIntent(to: "0x" + String(repeating: "22", count: 20), value: "500", data: "0x")
    private let other = EvmSendIntent(to: "0x" + String(repeating: "22", count: 20), value: "501", data: "0x")

    private var record: EvmPendingSendRecord {
        EvmPendingSendRecord(hash: recordedHash, nonce: 7, intent: intent, recordedAt: Date(), earlierHashes: [earlier])
    }

    func testNothingRecordedSendsAtTheNextNonce() {
        let decision = EvmPendingSendGate.decide(record: nil, intent: intent, latestNonce: .failed, receipt: .failed)
        XCTAssertEqual(decision, .noPriorSend)
        XCTAssertFalse(decision.stopsSend)
    }

    func testAReceiptThatSucceededStopsTheSendAndKeepsTheRecordUntilThatWasSeen() {
        let decision = EvmPendingSendGate.decide(
            record: record, intent: intent, latestNonce: .value(8), receipt: .found(hash: earlier, succeeded: true)
        )
        XCTAssertEqual(decision, .priorSendSucceeded(hash: earlier))
        XCTAssertFalse(decision.clearsRecord)
        XCTAssertTrue(decision.stopsSend)
    }

    func testARevertedReceiptClearsAndContinues() {
        let decision = EvmPendingSendGate.decide(
            record: record, intent: other, latestNonce: .value(8), receipt: .found(hash: recordedHash, succeeded: false)
        )
        XCTAssertEqual(decision, .priorSendReverted)
        XCTAssertTrue(decision.clearsRecord)
        XCTAssertFalse(decision.stopsSend)
    }

    /// A used nonce alone does not tell which transaction used it: the receipt may be on a node that was not asked.
    func testAUsedNonceWithoutAReceiptStopsTheSendAndKeepsTheRecordUntilThatWasSeen() {
        for candidate in [intent, other] {
            let decision = EvmPendingSendGate.decide(
                record: record, intent: candidate, latestNonce: .value(8), receipt: .notFound
            )
            XCTAssertEqual(decision, .priorSendUnverified(hash: recordedHash))
            XCTAssertFalse(decision.clearsRecord)
            XCTAssertTrue(decision.stopsSend)
        }
    }

    func testTheSameIntentStillUnresolvedIsSignedAgainAtTheRecordedNonce() {
        let decision = EvmPendingSendGate.decide(record: record, intent: intent, latestNonce: .value(7), receipt: .notFound)
        XCTAssertEqual(decision, .replace(nonce: 7))
        XCTAssertFalse(decision.clearsRecord)
        XCTAssertFalse(decision.stopsSend)
    }

    func testAnotherIntentWhileUnresolvedIsRefusedAndKeepsTheRecord() {
        let decision = EvmPendingSendGate.decide(record: record, intent: other, latestNonce: .value(7), receipt: .notFound)
        XCTAssertEqual(decision, .refuseUnresolved)
        XCTAssertFalse(decision.clearsRecord)
        XCTAssertTrue(decision.stopsSend)
    }

    func testALatestNonceBelowTheRecordedOneIsStillUnresolved() {
        // A node behind the one that took the transaction: nothing is cleared on its word.
        XCTAssertEqual(
            EvmPendingSendGate.decide(record: record, intent: other, latestNonce: .value(3), receipt: .notFound),
            .refuseUnresolved
        )
    }

    func testASendBehindAnUnusedNonceIsHeldForADay() {
        let record = record
        let day = EvmPendingSendGate.nonceGapHold
        XCTAssertEqual(day, 24 * 60 * 60)
        // Before a day has passed, also when the clock was set back a little.
        for age in [0, day - 1, -(day - 1)] {
            let now = record.recordedAt.addingTimeInterval(age)
            XCTAssertEqual(
                EvmPendingSendGate.decide(record: record, intent: other, latestNonce: .value(6), receipt: .notFound, now: now),
                .refuseUnresolved, "\(age)"
            )
            XCTAssertEqual(
                EvmPendingSendGate.decide(record: record, intent: intent, latestNonce: .value(6), receipt: .notFound, now: now),
                .replace(nonce: 7), "\(age)"
            )
        }
        // After it. A clock set back by a day or more can't tell how much is left.
        for age in [day, 400 * day, -day] {
            let now = record.recordedAt.addingTimeInterval(age)
            for candidate in [intent, other] {
                let decision = EvmPendingSendGate.decide(
                    record: record, intent: candidate, latestNonce: .value(6), receipt: .notFound, now: now
                )
                XCTAssertEqual(decision, .priorSendUnverified(hash: recordedHash), "\(age)")
                XCTAssertFalse(decision.clearsRecord)
                XCTAssertTrue(decision.stopsSend)
            }
            // The next nonce of the account can be mined at any time, so age settles nothing there.
            XCTAssertEqual(
                EvmPendingSendGate.decide(record: record, intent: other, latestNonce: .value(7), receipt: .notFound, now: now),
                .refuseUnresolved, "\(age)"
            )
            XCTAssertEqual(
                EvmPendingSendGate.decide(record: record, intent: other, latestNonce: .value(6), receipt: .failed, now: now),
                .refuseLookupFailed, "\(age)"
            )
        }
    }

    func testAFailedLookupRefusesAndKeepsTheRecord() {
        for (nonce, receipt) in [
            (EvmNonceLookup.failed, EvmReceiptLookup.notFound),
            (.failed, .found(hash: recordedHash, succeeded: true)),
            (.value(8), .failed),
            (.value(7), .failed)
        ] {
            let decision = EvmPendingSendGate.decide(record: record, intent: intent, latestNonce: nonce, receipt: receipt)
            XCTAssertEqual(decision, .refuseLookupFailed, "\(nonce) \(receipt)")
            XCTAssertFalse(decision.clearsRecord)
            XCTAssertTrue(decision.stopsSend)
        }
    }

    func testIntentsCompareWithoutRegardToHexCase() {
        XCTAssertEqual(
            EvmSendIntent(to: "0xABCDEF", value: "1", data: "0xDEAD"),
            EvmSendIntent(to: "abcdef", value: "1", data: "dead")
        )
    }

    func testRecordsListEveryHashSignedAtTheNonce() {
        XCTAssertEqual(record.allHashes, [recordedHash, earlier])
    }
}
