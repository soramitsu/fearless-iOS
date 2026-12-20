import Foundation
import SSFUtils
import XCTest
@testable import fearless

final class SubstratePendingSendGateTests: XCTestCase {
    private let record = SubstratePendingSendRecord(
        hash: "0x" + String(repeating: "5a", count: 32),
        nonce: 12,
        mortalityEndBlock: 164,
        recordedAt: Date(timeIntervalSince1970: 1000)
    )

    private func decide(
        _ record: SubstratePendingSendRecord?,
        head: SubstrateHeadLookup,
        nonce: SubstrateNonceLookup
    ) -> SubstratePriorSendDecision {
        SubstratePendingSendGate.decide(record: record, finalizedHead: head, accountNonce: nonce)
    }

    func testNoRecordLetsTheSendGoWhateverTheLookups() {
        XCTAssertEqual(decide(nil, head: .failed, nonce: .failed), .noPriorSend)
        XCTAssertEqual(decide(nil, head: .value(1), nonce: .value(1)), .noPriorSend)
    }

    func testAMovedNonceReportsTheEarlierExtrinsicAndStops() {
        let decision = decide(record, head: .value(100), nonce: .value(13))
        XCTAssertEqual(decision, .priorSendIncluded(hash: record.hash))
        XCTAssertTrue(decision.clearsRecord)
        XCTAssertTrue(decision.stopsSend)
        // A moved nonce wins even after the mortality: the earlier extrinsic used it.
        XCTAssertEqual(decide(record, head: .value(500), nonce: .value(20)), .priorSendIncluded(hash: record.hash))
    }

    func testAnUnchangedNonceAfterTheMortalityLetsTheSendGo() {
        let decision = decide(record, head: .value(165), nonce: .value(12))
        XCTAssertEqual(decision, .priorSendExpired)
        XCTAssertTrue(decision.clearsRecord)
        XCTAssertFalse(decision.stopsSend)
        // A nonce below the recorded one (the pool dropped an earlier entry) has not moved either.
        XCTAssertEqual(decide(record, head: .value(165), nonce: .value(11)), .priorSendExpired)
    }

    func testAnExtrinsicThatCanStillBeIncludedRefusesTheSend() {
        for head: UInt64 in [0, 100, 163, 164] {
            let decision = decide(record, head: .value(head), nonce: .value(12))
            XCTAssertEqual(decision, .refuseUnresolved, "head \(head)")
            XCTAssertFalse(decision.clearsRecord)
            XCTAssertTrue(decision.stopsSend)
        }
    }

    func testAnImmortalExtrinsicIsSettledOnlyByItsNonce() {
        let immortal = SubstratePendingSendRecord(
            hash: record.hash,
            nonce: 12,
            mortalityEndBlock: nil,
            recordedAt: record.recordedAt
        )
        XCTAssertEqual(decide(immortal, head: .value(UInt64.max), nonce: .value(12)), .refuseUnresolved)
        XCTAssertEqual(decide(immortal, head: .value(1), nonce: .value(13)), .priorSendIncluded(hash: record.hash))
    }

    func testAFailedLookupRefusesAndKeepsTheRecord() {
        for (head, nonce) in [
            (SubstrateHeadLookup.failed, SubstrateNonceLookup.value(13)),
            (.value(500), .failed),
            (.failed, .failed)
        ] {
            let decision = decide(record, head: head, nonce: nonce)
            XCTAssertEqual(decision, .refuseLookupFailed)
            XCTAssertFalse(decision.clearsRecord)
            XCTAssertTrue(decision.stopsSend)
        }
    }

    func testTheScopeSeparatesWalletsChainsAndSenders() {
        let sender = Data(repeating: 0x51, count: 32)
        let other = Data(repeating: 0x52, count: 32)
        let scope = { (wallet: String?, chain: String, account: Data) in
            PendingSendJournals.substrateScope(walletId: wallet, chainId: chain, sender: account)
        }
        let expected = "substrate:wallet-a:0xabcd:0x" + String(repeating: "51", count: 32)
        XCTAssertEqual(scope("wallet-a", "0xABCD", sender), expected)
        XCTAssertNotEqual(scope("wallet-a", "0xabcd", sender), scope("wallet-b", "0xabcd", sender))
        XCTAssertNotEqual(scope("wallet-a", "0xabcd", sender), scope("wallet-a", "0xabce", sender))
        XCTAssertNotEqual(scope("wallet-a", "0xabcd", sender), scope("wallet-a", "0xabcd", other))
        XCTAssertEqual(scope(nil, "c", sender), scope("", "c", sender))
    }

    func testOnlyNodeRefusalsAreDefinite() {
        let definite: [Error] = [
            JSONRPCEngineError.requestNotSent,
            SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Inability to pay some fees"),
            SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Transaction has a bad signature"),
            SSFUtils.JSONRPCError(message: "Unknown Transaction", code: 1011, data: nil),
            SSFUtils.JSONRPCError(message: "Priority is too low: (1 vs 2)", code: 1014, data: nil)
        ]
        for error in definite {
            XCTAssertTrue(SubstrateSubmissionFailure.isDefiniteRefusal(error), "\(error)")
        }

        let inDoubt: [Error] = [
            JSONRPCEngineError.timeout,
            JSONRPCEngineError.submissionOutcomeUnknown,
            JSONRPCEngineError.remoteCancelled,
            JSONRPCEngineError.clientCancelled,
            SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Transaction is outdated"),
            SSFUtils.JSONRPCError(message: "Invalid Transaction: stale", code: 1010, data: nil),
            SSFUtils.JSONRPCError(message: "Transaction is temporarily banned", code: 1012, data: nil),
            SSFUtils.JSONRPCError(message: "Transaction Already Imported", code: 1013, data: nil),
            SSFUtils.JSONRPCError(message: "Internal error", code: -32603, data: nil),
            NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        ]
        for error in inDoubt {
            XCTAssertFalse(SubstrateSubmissionFailure.isDefiniteRefusal(error), "\(error)")
        }
    }
}
