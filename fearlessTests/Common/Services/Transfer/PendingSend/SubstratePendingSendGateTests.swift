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
        XCTAssertFalse(decision.clearsRecord, "It stays until the user has seen the stop")
        XCTAssertTrue(decision.stopsSend)
        // A moved nonce wins even after the mortality: the earlier extrinsic used it.
        XCTAssertEqual(decide(record, head: .value(500), nonce: .value(20)), .priorSendIncluded(hash: record.hash))
    }

    func testAnUnchangedNonceAfterTheMortalityLetsTheSendGo() {
        let decision = decide(record, head: .value(165), nonce: .value(12))
        XCTAssertEqual(decision, .priorSendExpired)
        XCTAssertTrue(decision.clearsRecord)
        XCTAssertFalse(decision.stopsSend)
    }

    /// A transfer that empties its account removes it, and a later deposit starts its nonce again at 0. The nonce
    /// then can't tell whether the extrinsic was included, not even for one recorded at 0.
    func testANonceThatWentBackOrIsZeroLeavesTheOutcomeUnverified() {
        for (recorded, nonce) in [(7, 0), (7, 3), (7, 6), (0, 0)] as [(UInt32, UInt32)] {
            let earlier = entry("0xa", nonce: recorded, end: 164), what = "recorded \(recorded), now \(nonce)"
            let decision = decide(earlier, head: .value(165), nonce: .value(nonce))
            XCTAssertEqual(decision, .priorSendUnverified(hash: "0xa"), what)
            XCTAssertFalse(decision.clearsRecord, what)
            XCTAssertTrue(decision.stopsSend, what)
            XCTAssertEqual(decide(earlier, head: .value(164), nonce: .value(nonce)), .refuseUnresolved, what)
        }
        XCTAssertEqual(decide(entry("0xa", nonce: 0, end: 164), head: .value(165), nonce: .value(1)), .priorSendIncluded(hash: "0xa"))
        XCTAssertEqual(decide(entry("0xa", nonce: 7, end: nil), head: .value(165), nonce: .value(0)), .refuseUnresolved)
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

    // MARK: - The account a record holds

    private let sender = Data(repeating: 0x51, count: 32)
    private let senderHex = "0x" + String(repeating: "51", count: 32)

    func testTheScopeIsTheChainAndTheSenderAndNoWallet() throws {
        let scope = try XCTUnwrap(SubstratePendingSendScope(chainId: "0xABCD", sender: sender))
        XCTAssertEqual(scope.key, "substrate:abcd:" + senderHex)
        // The same chain and account, however they are written.
        XCTAssertEqual(SubstratePendingSendScope(chainId: "abcd", sender: senderHex.uppercased()), scope)
        XCTAssertNotEqual(SubstratePendingSendScope(chainId: "abce", sender: sender), scope)
        XCTAssertNotEqual(SubstratePendingSendScope(chainId: "abcd", sender: Data(repeating: 0x52, count: 32)), scope)
        XCTAssertNil(SubstratePendingSendScope(chainId: "", sender: sender))
        XCTAssertNil(SubstratePendingSendScope(chainId: "0x", sender: sender))
        XCTAssertNil(SubstratePendingSendScope(chainId: "abcd", sender: Data()))
    }

    /// The keys earlier versions wrote, `substrate:<wallet>:<chain>:<sender>`, still name their account.
    func testAnEntryOfAnEarlierVersionBelongsToItsAccountInEveryWallet() throws {
        let scope = try XCTUnwrap(SubstratePendingSendScope(chainId: "abcd", sender: sender))
        for key in [
            scope.key,
            "substrate:wallet-a:abcd:" + senderHex,
            "substrate:wallet-b:0xabcd:" + senderHex,
            "substrate:-:abcd:" + senderHex,
            "substrate:a:wallet:with:colons:abcd:" + senderHex
        ] {
            XCTAssertTrue(scope.owns(key: key), key)
        }
        for key in [
            "substrate:wallet-a:abce:" + senderHex,
            "substrate:wallet-a:abcd:0x" + String(repeating: "52", count: 32),
            "evm:abcd:" + senderHex,
            "abcd:" + senderHex,
            "substrate:" + senderHex,
            "substrate:abcd",
            ""
        ] {
            XCTAssertFalse(scope.owns(key: key), key)
        }
    }

    // MARK: - Several entries of one account

    private func entry(_ hash: String, nonce: UInt32, end: UInt64?) -> SubstratePendingSendRecord {
        SubstratePendingSendRecord(hash: hash, nonce: nonce, mortalityEndBlock: end, recordedAt: record.recordedAt)
    }

    private func resolve(
        _ entries: [String: SubstratePendingSendRecord],
        head: SubstrateHeadLookup,
        nonce: SubstrateNonceLookup
    ) -> SubstratePriorSendResolution {
        SubstratePendingSendGate.resolve(entries: entries, finalizedHead: head, accountNonce: nonce)
    }

    func testOneEntryIsSettledAsItsRecordIs() {
        let lookups: [(SubstrateHeadLookup, SubstrateNonceLookup)] = [
            (.failed, .failed), (.value(500), .failed), (.failed, .value(13)),
            (.value(100), .value(12)), (.value(164), .value(12)), (.value(165), .value(12)), (.value(100), .value(13))
        ]
        for (head, nonce) in lookups {
            let decision = decide(record, head: head, nonce: nonce)
            XCTAssertEqual(
                resolve(["a": record], head: head, nonce: nonce),
                SubstratePriorSendResolution(decision: decision, clearedKeys: decision.clearsRecord ? ["a"] : [])
            )
        }
        XCTAssertEqual(
            resolve([:], head: .failed, nonce: .failed),
            SubstratePriorSendResolution(decision: .noPriorSend, clearedKeys: [])
        )
    }

    /// Two wallets with one account each recorded a send: the account waits for the one that blocks longer.
    func testTheAccountIsHeldWhileAnyEntryIs() {
        let entries = ["a": entry("0xa", nonce: 12, end: 164), "b": entry("0xb", nonce: 12, end: 228)]

        XCTAssertEqual(
            resolve(entries, head: .value(164), nonce: .value(12)),
            SubstratePriorSendResolution(decision: .refuseUnresolved, clearedKeys: [])
        )
        XCTAssertEqual(
            resolve(entries, head: .value(200), nonce: .value(12)),
            SubstratePriorSendResolution(decision: .refuseUnresolved, clearedKeys: ["a"]),
            "The expired one goes; the other still holds"
        )
        XCTAssertEqual(
            resolve(entries, head: .value(229), nonce: .value(12)),
            SubstratePriorSendResolution(decision: .priorSendExpired, clearedKeys: ["a", "b"])
        )
    }

    /// Every hash is reported in nonce order, each until the user has seen it, before the next send goes.
    func testEachIncludedEntryIsReportedOnce() {
        let first = entry("0xb", nonce: 12, end: 164)
        let second = entry("0xa", nonce: 13, end: 164)

        XCTAssertEqual(
            resolve(["a": second, "b": first], head: .value(100), nonce: .value(14)),
            SubstratePriorSendResolution(decision: .priorSendIncluded(hash: "0xb"), clearedKeys: [])
        )
        XCTAssertEqual(
            resolve(["a": second], head: .value(100), nonce: .value(14)),
            SubstratePriorSendResolution(decision: .priorSendIncluded(hash: "0xa"), clearedKeys: [])
        )
        XCTAssertEqual(
            resolve(["a": second, "b": first], head: .value(100), nonce: .value(13)),
            SubstratePriorSendResolution(decision: .priorSendIncluded(hash: "0xb"), clearedKeys: []),
            "The later one can still be included and keeps its entry"
        )
    }

    func testEachUnverifiedEntryIsReportedOnce() {
        let first = entry("0xb", nonce: 3, end: 164), second = entry("0xa", nonce: 12, end: 164)

        XCTAssertEqual(
            resolve(["a": second, "b": first], head: .value(165), nonce: .value(5)),
            SubstratePriorSendResolution(decision: .priorSendIncluded(hash: "0xb"), clearedKeys: [])
        )
        XCTAssertEqual(
            resolve(["a": second], head: .value(165), nonce: .value(5)),
            SubstratePriorSendResolution(decision: .priorSendUnverified(hash: "0xa"), clearedKeys: [])
        )
        XCTAssertEqual(
            resolve(["a": second, "b": first], head: .value(165), nonce: .value(0)),
            SubstratePriorSendResolution(decision: .priorSendUnverified(hash: "0xb"), clearedKeys: [])
        )
    }

    func testAFailedLookupKeepsEveryEntry() {
        let entries = ["a": entry("0xa", nonce: 12, end: 1), "b": entry("0xb", nonce: 12, end: 228)]
        for (head, nonce) in [
            (SubstrateHeadLookup.failed, SubstrateNonceLookup.value(13)),
            (.value(500), .failed),
            (.failed, .failed)
        ] {
            XCTAssertEqual(
                resolve(entries, head: head, nonce: nonce),
                SubstratePriorSendResolution(decision: .refuseLookupFailed, clearedKeys: [])
            )
        }
    }

    func testOnlyNodeRefusalsAreDefinite() {
        let definite: [Error] = [
            JSONRPCEngineError.requestNotSent,
            MutationAuthorizationError.denied,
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
