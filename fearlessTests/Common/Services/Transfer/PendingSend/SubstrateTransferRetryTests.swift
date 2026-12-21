import Foundation
import SSFExtrinsicKit
import SSFUtils
import XCTest
@testable import fearless

enum SubstratePendingSendTestJournal {
    static let key = "substrate.pending_send_journal.v1"

    static func reset() {
        for suffix in ["", ".unreadable", ".unreadable_since"] {
            UserDefaults.standard.removeObject(forKey: key + suffix)
        }
    }

    static var isEmpty: Bool {
        UserDefaults.standard.data(forKey: key) == nil
    }
}

/// `author_submitExtrinsic` gives up after ten seconds although the node may have accepted the extrinsic. The
/// transfer is then in doubt, and a retry must not send it a second time with the next nonce.
final class SubstrateTransferRetryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SubstratePendingSendTestJournal.reset()
    }

    override func tearDown() {
        SubstratePendingSendTestJournal.reset()
        super.tearDown()
    }

    private func submit(_ fixture: SubstrateTransferFixture) async -> Result<String, Error> {
        do {
            return try .success(await fixture.service.submit(transfer: fixture.transfer()))
        } catch {
            return .failure(error)
        }
    }

    private func timedOut(_ fixture: SubstrateTransferFixture) async {
        fixture.extrinsic.submitted = .failure(JSONRPCEngineError.submissionOutcomeUnknown)
        _ = await submit(fixture)
        fixture.extrinsic.submitted = .success("0xreviewed-transfer")
        fixture.extrinsic.events = []
    }

    private func assertError(
        _ result: Result<String, Error>,
        _ expected: PendingSendError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error) = result else {
            return XCTFail("Expected \(expected)", file: file, line: line)
        }
        XCTAssertEqual(error as? PendingSendError, expected, file: file, line: line)
    }

    func testTimedOutSubmissionIsReportedInDoubtWithItsHash() async {
        let fixture = SubstrateTransferFixture()
        fixture.extrinsic.submitted = .failure(NSError(domain: "timeout", code: 1))

        let result = await submit(fixture)

        assertError(result, .outcomeUnknown(hash: fixture.extrinsic.draft.extrinsicHash))
        XCTAssertEqual(fixture.extrinsic.events, ["draft", "submit"], "Recorded before it left, no lookup without one")
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty)
    }

    func testRetryWhileTheExtrinsicCanStillBeIncludedIsRefusedAndSendsNothing() async {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.finalizedHead = .success(164)
        fixture.extrinsic.nextNonce = .success(12)

        let result = await submit(fixture)

        assertError(result, .priorSendUnresolved(canReplace: false))
        XCTAssertEqual(fixture.extrinsic.events, ["head", "nonce"], "The head is read before the nonce")
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1, "Nothing was sent a second time")
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty)
    }

    func testRetryAfterARestartIsStillRefused() async {
        await timedOut(SubstrateTransferFixture())
        let relaunched = SubstrateTransferFixture()

        let result = await submit(relaunched)

        assertError(result, .priorSendUnresolved(canReplace: false))
        XCTAssertEqual(relaunched.extrinsic.submitCalls, 0)
    }

    func testRetryReportsTheEarlierTransferOnceWhenTheNonceMoved() async throws {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.nextNonce = .success(13)

        let first = await submit(fixture)

        assertError(first, .priorSendSucceeded(hash: fixture.extrinsic.draft.extrinsicHash))
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1, "The retry was not sent")
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)

        // Reported once: the next transfer is sent.
        fixture.extrinsic.events = []
        let second = await submit(fixture)
        XCTAssertEqual(try second.get(), "0xreviewed-transfer")
        XCTAssertEqual(fixture.extrinsic.events, ["draft", "submit"])
    }

    func testRetryAfterTheMortalityPassedWithoutInclusionIsSent() async throws {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.finalizedHead = .success(165)
        fixture.extrinsic.nextNonce = .success(12)

        let result = await submit(fixture)

        XCTAssertEqual(try result.get(), "0xreviewed-transfer")
        XCTAssertEqual(fixture.extrinsic.events, ["head", "nonce", "draft", "submit"])
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    /// The timed-out transfer took the balance below the existential deposit: the chain removed the account, and the
    /// nonce started again when it was funded. Nobody can tell from it that the transfer was paid.
    func testRetryAfterTheAccountWasRemovedStopsOnceAndSaysTheOutcomeIsUnverified() async throws {
        for nonce: UInt32 in [0, 3] {
            let fixture = SubstrateTransferFixture()
            await timedOut(fixture)
            fixture.extrinsic.finalizedHead = .success(165)
            fixture.extrinsic.nextNonce = .success(nonce)

            guard case let .failure(error) = await submit(fixture), let stopped = error as? PendingSendError else {
                return XCTFail("The transfer may have been paid already, nonce \(nonce)")
            }

            XCTAssertEqual(stopped.description, "PendingSendError.priorSendUnverified")
            XCTAssertEqual(stopped.hash, fixture.extrinsic.draft.extrinsicHash)
            XCTAssertEqual(fixture.extrinsic.submitCalls, 1, "The retry was not sent, nonce \(nonce)")
            XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)

            let second = await submit(fixture)
            XCTAssertEqual(try second.get(), "0xreviewed-transfer", "Reported once: the next transfer is sent")
        }
    }

    // MARK: - The nonce in the finalized head, not the pool

    /// `system_accountNextIndex` counts the pool. A transfer only in the pool is not one that went through: it stays
    /// unresolved, and once its mortality passes unincluded the retry is sent.
    func testATransferOnlyInThePoolIsNotReportedAsGoneThroughAndKeepsItsRecord() async throws {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.nextNonce = .success(13)
        fixture.extrinsic.finalizedNonce = .success(12)

        let pooled = await submit(fixture)

        assertError(pooled, .priorSendUnresolved(canReplace: false))
        XCTAssertEqual(fixture.extrinsic.events, ["head", "nonce"], "The head is read before the nonce")
        XCTAssertEqual(fixture.extrinsic.nonceBlockHashes, [fixture.extrinsic.finalizedHeadHash])
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1)
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty, "The record stays")

        // The pool dropped it and its mortality passed: never reported as gone through, and the retry goes.
        fixture.extrinsic.events = []
        fixture.extrinsic.finalizedHead = .success(165)
        let retry = await submit(fixture)

        XCTAssertEqual(try retry.get(), "0xreviewed-transfer")
        XCTAssertEqual(fixture.extrinsic.events, ["head", "nonce", "draft", "submit"])
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    /// A finalized block included the transfer: reported once. The pool is not read (here it cannot be).
    func testAFinalizedNonceAboveTheRecordedOneReportsTheTransferOnce() async throws {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.nextNonce = .failure(NSError(domain: "pool", code: 3))
        fixture.extrinsic.finalizedNonce = .success(13)

        let first = await submit(fixture)

        assertError(first, .priorSendSucceeded(hash: fixture.extrinsic.draft.extrinsicHash))
        XCTAssertEqual(fixture.extrinsic.nonceBlockHashes, [fixture.extrinsic.finalizedHeadHash])
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)

        fixture.extrinsic.events = []
        let second = await submit(fixture)
        XCTAssertEqual(try second.get(), "0xreviewed-transfer")
        XCTAssertEqual(fixture.extrinsic.events, ["draft", "submit"])
    }

    func testAFailedReadOfTheFinalizedStateRefusesAndKeepsTheRecord() async {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.nextNonce = .success(13)
        fixture.extrinsic.finalizedNonce = .failure(NSError(domain: "state", code: 4))

        let result = await submit(fixture)

        assertError(result, .priorSendCheckFailed)
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1)
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty, "The record stays")
    }

    func testAHeadThatCannotBeReadRefusesWithoutAskingForTheNonce() async {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.finalizedHead = .failure(NSError(domain: "node", code: 1))
        fixture.extrinsic.nextNonce = .success(13)

        let result = await submit(fixture)

        assertError(result, .priorSendCheckFailed)
        XCTAssertEqual(fixture.extrinsic.events, ["head"])
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty)
    }

    func testANonceThatCannotBeReadRefusesAndKeepsTheRecord() async {
        let fixture = SubstrateTransferFixture()
        await timedOut(fixture)
        fixture.extrinsic.finalizedHead = .success(500)
        fixture.extrinsic.nextNonce = .failure(NSError(domain: "node", code: 2))

        let result = await submit(fixture)

        assertError(result, .priorSendCheckFailed)
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1)
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty)
    }

    func testANodeRefusalClearsTheRecordAndKeepsTheNodeError() async {
        let fixture = SubstrateTransferFixture()
        let refusal = SSFUtils.JSONRPCError(
            message: "Invalid Transaction",
            code: 1010,
            data: "Inability to pay some fees"
        )
        fixture.extrinsic.submitted = .failure(refusal)

        let result = await submit(fixture)

        guard case let .failure(error) = result else {
            return XCTFail("Expected the refusal")
        }
        XCTAssertEqual((error as? SSFUtils.JSONRPCError)?.code, 1010)
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    func testAlreadyImportedAndAStaleNonceAreInDoubt() async {
        for refusal in [
            SSFUtils.JSONRPCError(message: "Transaction Already Imported", code: 1013, data: nil),
            SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Transaction is outdated")
        ] {
            SubstratePendingSendTestJournal.reset()
            let fixture = SubstrateTransferFixture()
            fixture.extrinsic.submitted = .failure(refusal)

            let result = await submit(fixture)

            assertError(result, .outcomeUnknown(hash: fixture.extrinsic.draft.extrinsicHash))
            XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty)
        }
    }

    func testAFailureBeforeTheExtrinsicLeftKeepsItsErrorAndNoRecord() async {
        let fixture = SubstrateTransferFixture()
        fixture.extrinsic.builder.failure = SubstrateTransferFailure.builder

        let result = await submit(fixture)

        guard case let .failure(error) = result else {
            return XCTFail("Expected the builder failure")
        }
        XCTAssertEqual(error as? SubstrateTransferFailure, .builder)
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    func testXorlessTransferPassesTheSameGate() async {
        let fixture = SubstrateTransferFixture()
        fixture.extrinsic.submitted = .failure(JSONRPCEngineError.submissionOutcomeUnknown)
        do {
            _ = try await fixture.service.submit(transfer: fixture.xorlessTransfer())
            XCTFail("Expected an unknown outcome")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .outcomeUnknown(hash: fixture.extrinsic.draft.extrinsicHash))
        }

        fixture.extrinsic.submitted = .success("0xreviewed-transfer")
        do {
            _ = try await fixture.service.submit(transfer: fixture.xorlessTransfer())
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .priorSendUnresolved(canReplace: false))
        }
        XCTAssertEqual(fixture.extrinsic.submitCalls, 1)
    }

    /// An immortal extrinsic never expires: in doubt, it would hold the sender until the nonce moved.
    func testATransferWithoutAMortalityEndIsRefusedWithNothingRecordedOrSubmitted() async {
        let fixture = SubstrateTransferFixture()
        fixture.extrinsic.draft = SSFExtrinsicKit.ExtrinsicSubmissionDraft(
            extrinsicHash: "0x" + String(repeating: "5b", count: 32),
            nonce: 12,
            mortalityEndBlock: nil
        )

        let result = await submit(fixture)

        assertError(result, .mortalEraUnavailable)
        XCTAssertEqual(fixture.extrinsic.events, ["draft"], "Nothing left the app")
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty, "Nothing was recorded")
        XCTAssertEqual(
            PendingSendError.mortalEraUnavailable.message(locale: Locale(identifier: "en")),
            "A mortal transaction era is unavailable, so nothing was signed or sent. Try again in a moment."
        )
    }

    func testASuccessfulTransferLeavesNoRecord() async throws {
        let fixture = SubstrateTransferFixture()

        let result = await submit(fixture)

        XCTAssertEqual(try result.get(), "0xreviewed-transfer")
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }
}
