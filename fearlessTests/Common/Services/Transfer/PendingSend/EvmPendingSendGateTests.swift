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
