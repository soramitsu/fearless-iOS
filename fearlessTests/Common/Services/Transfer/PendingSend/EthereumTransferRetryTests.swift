import BigInt
import Web3
import XCTest
@testable import fearless

/// A native or ERC-20 transfer whose broadcast ended without a hash (a timeout, a dropped connection, a node error
/// the wallet does not know) may already be in the pool. Confirming again used to sign a new transaction at the next
/// pending nonce, so both could be mined and the person paid twice.
final class EthereumTransferRetryTests: XCTestCase {
    private var node: EvmRetryNode!
    private var key: EthereumPrivateKey!

    override func setUpWithError() throws {
        try super.setUpWithError()
        EvmPendingSendTestJournal.reset()
        node = EvmRetryNode()
        // A public scalar test vector; the node is in memory.
        key = try EthereumPrivateKey(privateKey: Array(repeating: 0, count: 31) + [9])
    }

    override func tearDown() {
        EvmPendingSendTestJournal.reset()
        super.tearDown()
    }

    // MARK: - Defect: a retry after an unknown outcome paid twice

    func testTimedOutNativeSendIsReportedWithItsHashAndConfirmingAgainCannotPayTwice() async throws {
        node.plan(.acceptAndLoseReply)
        let first = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        XCTAssertEqual(first.error as? PendingSendError, .outcomeUnknown(hash: firstHash))

        // The person confirms the same transfer again.
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        node.mineAll()

        XCTAssertEqual(node.landed.count, 1, "Only one of the two attempts may be mined")
        XCTAssertEqual(Set(node.broadcasts.map(\.nonce)), [7], "The retry must reuse the recorded nonce")
    }

    func testTimedOutErc20SendCannotBeFollowedByASecondPayment() async throws {
        node.plan(.acceptAndLoseReply)
        let first = await submit(EthereumTransferFixture.transfer(.erc20, amount: 70))
        XCTAssertEqual(first.error as? PendingSendError, try .outcomeUnknown(hash: XCTUnwrap(node.broadcasts.first?.hash)))

        _ = await submit(EthereumTransferFixture.transfer(.erc20, amount: 70))
        node.mineAll()

        XCTAssertEqual(node.landed.count, 1)
        XCTAssertEqual(Set(node.broadcasts.map(\.nonce)), [7])
    }

    func testAnotherTransferWhileTheEarlierIsUnresolvedIsRefusedBeforeSigning() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))

        let other = await submit(EthereumTransferFixture.transfer(amount: 501))

        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: true))
        XCTAssertEqual(node.broadcasts.count, 1, "Nothing else may be broadcast")
        node.mineAll()
        XCTAssertEqual(node.landed.count, 1)
    }

    func testTheRecordSurvivesARestartOfTheService() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))

        // A new service, as after the app was killed and opened again.
        let other = await submit(EthereumTransferFixture.transfer(amount: 900))

        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: true))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testAlreadyKnownAndNonceTooLowAreInDoubtAndKeepTheRecord() async throws {
        node.plan(.acceptAndAnswer(code: -32000, message: "already known"))
        let known = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(known.error as? PendingSendError, try .outcomeUnknown(hash: XCTUnwrap(node.broadcasts.last?.hash)))

        node.mineAll()
        // Reported until the user has seen it, then cleared.
        let reported = await submit(EthereumTransferFixture.transfer(amount: 500))
        try seen(reported)
        node.plan(.acceptAndAnswer(code: -32000, message: "nonce too low"))
        let low = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(low.error as? PendingSendError, try .outcomeUnknown(hash: XCTUnwrap(node.broadcasts.last?.hash)))
    }

    // MARK: - What the next send finds

    func testEarlierSendThatWentThroughIsReportedOnceAndStopsThisSend() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        let retry = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(retry.error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)
        XCTAssertLessThan(
            try XCTUnwrap(node.requests.firstIndex(of: "eth_getTransactionCount:latest")),
            try XCTUnwrap(node.requests.firstIndex(of: "eth_getTransactionReceipt")),
            "The nonce is read before the receipt"
        )

        // Nobody saw that either: it is told again, and nothing is sent.
        let again = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(again.error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)

        // Seen: a deliberate new transfer goes out at the next nonce.
        try seen(again)
        let next = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
    }

    func testRevertedEarlierSendIsClearedAndThisSendTakesTheNextNonce() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        node.mineAll(succeeded: false)

        let next = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.hash, next.hash)
    }

    /// Public endpoints spread requests over several nodes: one counted the payment, the next has no receipt of it yet.
    /// The payment was made, so confirming it again must not pay twice.
    func testAUsedNonceWithoutAReceiptStopsTheSamePaymentUntilThatWasSeen() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()
        node.missingReceiptAnswers = .max

        for _ in 0 ..< 2 {
            let retry = await submit(EthereumTransferFixture.transfer(amount: 500))
            XCTAssertEqual(retry.error as? PendingSendError, .priorSendUnverified(hash: firstHash))
        }
        XCTAssertEqual(node.requests.filter { $0 == "eth_getTransactionReceipt" }.count, 8, "Four reads each time")
        XCTAssertEqual(node.receiptWaits, [2, 2, 2, 2, 2, 2])
        XCTAssertEqual(node.broadcasts.count, 1, "Nothing was signed")
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.hash, firstHash)

        // The user closed the sheet and confirmed again: that is a new payment, at the next nonce.
        PendingSendReceipts.seen(hash: firstHash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.map(\.nonce), [7, 8])
    }

    /// The node asked first was a block behind. The receipts are read again, so the same confirm tells the truth.
    func testAReceiptThatIsMissingAtFirstIsToldAsSentInTheSameConfirm() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let hash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        for missing in 1 ... 3 {
            node.missingReceiptAnswers = missing
            let waitsBefore = node.receiptWaits.count
            let told = await submit(EthereumTransferFixture.transfer(amount: 500))
            XCTAssertEqual(told.error as? PendingSendError, .priorSendSucceeded(hash: hash), "\(missing)")
            XCTAssertEqual(node.receiptWaits.count - waitsBefore, missing)
        }
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    /// A transfer that reverted is found the same way: nothing moved, so this one goes.
    func testARevertedReceiptThatIsMissingAtFirstLetsTheNextSendGo() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        node.mineAll(succeeded: false)
        node.missingReceiptAnswers = 1

        let next = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
    }

    func testAReadThatFailsOrIsCancelledAfterAMissingReceiptIsAFailedCheck() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let hash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        node.missingReceiptAnswers = 1
        node.duringReceiptWait = { self.node.failReceiptLookup = true }
        let failed = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(failed.error as? PendingSendError, .priorSendCheckFailed)

        node.failReceiptLookup = false
        node.missingReceiptAnswers = 1
        node.duringReceiptWait = { throw CancellationError() }
        let cancelled = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(cancelled.error as? PendingSendError, .priorSendCheckFailed)

        XCTAssertEqual(node.broadcasts.count, 1)
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.hash, hash)
    }

    /// While the nonce is unused a missing receipt is expected: there is nothing to wait for.
    func testAMissingReceiptOfAnUnusedNonceIsReadOnce() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))

        let other = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: true))
        XCTAssertEqual(node.requests.filter { $0 == "eth_getTransactionReceipt" }.count, 1)
        XCTAssertEqual(node.receiptWaits, [])
    }

    /// The first answers had no receipt and nobody saw the sheet; the next attempt finds it.
    func testAReceiptThatShowsLaterIsToldAsSent() async throws {
        let sent = await submit(EthereumTransferFixture.transfer(amount: 500))
        let hash = try XCTUnwrap(sent.hash)
        node.mineAll()
        node.missingReceiptAnswers = .max
        let unverified = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(unverified.error as? PendingSendError, .priorSendUnverified(hash: hash))

        node.missingReceiptAnswers = 0
        let told = await submit(EthereumTransferFixture.transfer(amount: 500))

        XCTAssertEqual(told.error as? PendingSendError, .priorSendSucceeded(hash: hash))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    /// Another wallet with the same key used the nonce. This one can't tell that from a missing receipt.
    func testEarlierSendWhoseNonceWasUsedElsewhereStopsThisSendOnce() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.useNextNonceElsewhere()

        let stopped = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(stopped.error as? PendingSendError, .priorSendUnverified(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)

        try seen(stopped)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
    }

    // MARK: - Defect: a payment behind a nonce that nobody uses held the account for good

    /// The payment took the nonce after another app's waiting transaction, and that one was dropped. Nothing can be
    /// mined at the payment's nonce any more, and it held the account until something used the nonce before it.
    func testASendBehindANonceNobodyUsedHoldsTheAccountForADayAndNoLonger() async throws {
        let firstHash = try await submitBehindADroppedTransaction()

        for age in [0, dayInSeconds - 600] {
            try EvmPendingSendTestJournal.age(scope, by: age)
            let refused = await submit(EthereumTransferFixture.transfer(amount: 600))
            XCTAssertEqual(refused.error as? PendingSendError, .priorSendUnresolved(canReplace: true), "\(age)")
        }

        try EvmPendingSendTestJournal.age(scope, by: dayInSeconds)
        for amount in [500, 600] {
            let told = await submit(EthereumTransferFixture.transfer(amount: BigUInt(amount)))
            XCTAssertEqual(told.error as? PendingSendError, .priorSendUnverified(hash: firstHash), "\(amount)")
        }
        XCTAssertEqual(node.broadcasts.count, 1, "Nothing was signed")

        PendingSendReceipts.seen(hash: firstHash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.map(\.nonce), [8, 7], "The next payment takes the nonce that was missing")
    }

    /// Nodes count from when they got a copy, so one signed again can be mined for as long as the first could.
    func testACopySignedAgainBehindAnUnusedNonceStartsTheDayAnew() async throws {
        _ = try await submitBehindADroppedTransaction()
        try EvmPendingSendTestJournal.age(scope, by: dayInSeconds - 600)

        node.setGasPrice("0x70")
        let again = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(again.hash, node.broadcasts.last?.hash)
        XCTAssertEqual(node.broadcasts.map(\.nonce), [8, 8])

        let record = try XCTUnwrap(PendingSendJournals.evm.record(for: scope))
        XCTAssertLessThan(abs(record.recordedAt.timeIntervalSinceNow), 60)
        let other = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: true))
    }

    private let dayInSeconds: TimeInterval = 24 * 60 * 60

    private func submitBehindADroppedTransaction() async throws -> String {
        node.waitingElsewhere = 1
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        node.waitingElsewhere = 0
        node.dropPool()
        let sent = try XCTUnwrap(node.broadcasts.first)
        XCTAssertEqual(sent.nonce, 8)
        return sent.hash
    }

    func testLookupFailureRefusesAndKeepsTheRecord() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)

        node.failNonceLookup = true
        let nonceFailed = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(nonceFailed.error as? PendingSendError, .priorSendCheckFailed)

        node.failNonceLookup = false
        node.failReceiptLookup = true
        let receiptFailed = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(receiptFailed.error as? PendingSendError, .priorSendCheckFailed)
        XCTAssertEqual(node.broadcasts.count, 1)

        node.failReceiptLookup = false
        node.mineAll()
        let resolved = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(resolved.error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
    }

    func testNodeRefusalClearsTheRecordAndKeepsTheNodeError() async throws {
        node.plan(.refuse(code: -32000, message: "insufficient funds for gas * price + value"))
        let refused = await submit(EthereumTransferFixture.transfer(amount: 500))

        let rpcError = try XCTUnwrap(refused.error as? RPCResponse<EthereumData>.Error)
        XCTAssertEqual(rpcError.code, -32000)
        XCTAssertNil(try PendingSendJournals.evm.record(for: scope))

        let next = await submit(EthereumTransferFixture.transfer(amount: 400))
        XCTAssertNotNil(next.hash)
        XCTAssertFalse(node.requests.contains("eth_getTransactionCount:latest"), "Nothing was left to check")
    }

    func testRefusedReplacementKeepsTheTransactionItWouldHaveReplaced() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)

        node.setGasPrice("0x65")
        node.plan(.refuse(code: -32000, message: "replacement transaction underpriced"))
        let replacement = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertNotNil(replacement.error as? RPCResponse<EthereumData>.Error)
        XCTAssertEqual(node.broadcasts.count, 2)
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.hash, firstHash)

        node.mine(hash: firstHash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(next.error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
    }

    func testAnEarlierHashAtTheSameNonceIsStillFoundWhenItIsTheOneMined() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)

        node.setGasPrice("0x70")
        node.plan(.acceptAndLoseReply)
        let replacement = await submit(EthereumTransferFixture.transfer(amount: 500))
        let replacementHash = try XCTUnwrap(node.broadcasts.last?.hash)
        XCTAssertNotEqual(firstHash, replacementHash)
        XCTAssertEqual(replacement.error as? PendingSendError, .outcomeUnknown(hash: replacementHash))
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.earlierHashes, [firstHash])

        // Another node kept and mined the first one.
        node.mine(hash: firstHash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(next.error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        XCTAssertEqual(node.landed.count, 1)
    }

    /// The app was closed, or the screen was gone, before the receipt came up. The next confirm says that the payment
    /// went through, for as long as nobody has seen that, and sends nothing.
    func testAHashNobodySawIsToldBeforeTheNextSend() async throws {
        let sent = await submit(EthereumTransferFixture.transfer(amount: 500))
        let hash = try XCTUnwrap(sent.hash)
        XCTAssertEqual(hash, node.broadcasts.first?.hash)

        // Not mined yet: another payment waits.
        let early = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(early.error as? PendingSendError, .priorSendUnresolved(canReplace: true))

        node.mineAll()
        for _ in 0 ..< 2 {
            let told = await submit(EthereumTransferFixture.transfer(amount: 500))
            XCTAssertEqual(told.error as? PendingSendError, .priorSendSucceeded(hash: hash))
        }
        XCTAssertEqual(node.landed.count, 1, "The payment was made once")

        PendingSendReceipts.seen(hash: hash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
    }

    /// The receipt was on screen: the next payment goes at once, mined or not.
    func testASendWhoseReceiptWasSeenHoldsNothing() async throws {
        let sent = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(node.requests.filter { $0.hasPrefix("eth_getTransactionCount") }, ["eth_getTransactionCount:pending"])

        try PendingSendReceipts.seen(hash: XCTUnwrap(sent.hash))
        XCTAssertNil(try PendingSendJournals.evm.record(for: scope))
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertNotNil(next.hash)
        XCTAssertFalse(node.requests.contains("eth_getTransactionReceipt"), "Nothing was left to check")
        XCTAssertEqual(node.broadcasts.count, 2)
    }

    // MARK: - Helpers

    /// The sheet with this result was on screen and the user closed it.
    private func seen(_ outcome: Outcome) throws {
        let error = try XCTUnwrap(outcome.error as? PendingSendError)
        PendingSendReceipts.seen(hash: try XCTUnwrap(error.hash))
    }

    private var scope: String {
        PendingSendJournals.evmScope(chainId: "11155111", sender: key.address.hex(eip55: false))
    }

    private struct Outcome {
        let hash: String?
        let error: Error?
    }

    /// A new service each time, as each send screen makes one.
    private func submit(_ transfer: Transfer) async -> Outcome {
        let service = EthereumTransferService(
            ws: Web3(provider: node).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false),
            receiptReads: node.receiptReads
        )
        do {
            return try Outcome(hash: await service.submit(transfer: transfer), error: nil)
        } catch {
            return Outcome(hash: nil, error: error)
        }
    }
}
