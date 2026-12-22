import BigInt
import SoraFoundation
import SSFModels
import Web3
import XCTest
@testable import fearless

/// An EVM send whose broadcast never reached a pool, or that the app stopped between recording and broadcasting, used
/// to hold its account on its chain for good: the record has no expiry, and every send but the same transfer was
/// refused while its nonce stayed unused. The person can now cancel it with a 0-value transaction from the account to
/// itself at the recorded nonce.
final class EvmPendingSendCancelTests: XCTestCase {
    private var node: EvmRetryNode!
    private var key: EthereumPrivateKey!

    override func setUpWithError() throws {
        try super.setUpWithError()
        EvmPendingSendTestJournal.reset()
        node = EvmRetryNode()
        // A public scalar test vector; the node is in memory.
        key = try EthereumPrivateKey(privateKey: Array(repeating: 0, count: 31) + [13])
    }

    override func tearDown() {
        EvmPendingSendTestJournal.reset()
        super.tearDown()
    }

    // MARK: - Pricing

    func testCancelFeesAreBumpedAboveTheCopyTheNodeKnows() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"

        let quote = try await quoteCancel().get()

        // The pooled copy has max fee 100 and tip 3: each is raised by 10%, rounded up.
        XCTAssertEqual(quote.nonce, 7)
        XCTAssertEqual(quote.fees, EvmCancelFees(maxFeePerGas: 110, maxPriorityFeePerGas: 4, gasLimit: 21000))
        XCTAssertEqual(quote.maximumFee, 110 * 21000)
        XCTAssertTrue(node.requests.contains("eth_getTransactionByHash"))

        let hash = try await cancel(confirmed: quote.maximumFee).get()

        let sent = try XCTUnwrap(node.broadcasts.last)
        XCTAssertEqual(sent.hash, hash)
        XCTAssertNotEqual(hash, original)
        XCTAssertEqual(sent.nonce, 7, "The cancel takes the recorded nonce")
        XCTAssertEqual(sent.to, key.address.hex(eip55: false), "From the sender to itself")
        XCTAssertEqual(sent.value, 0)
        XCTAssertEqual(sent.data, [])
        XCTAssertTrue(sent.typed)
        XCTAssertEqual(sent.maxFeePerGas, 110)
        XCTAssertEqual(sent.maxPriorityFeePerGas, 4)
        XCTAssertEqual(sent.gasLimit, 21000)
    }

    func testCancelTakesTheCurrentEstimateWhenTheNodeKnowsNoCopy() async throws {
        _ = try await unresolvedTransfer()
        node.dropPool()
        node.gasEstimate = "0x5208"

        let quote = try await quoteCancel().get()

        XCTAssertEqual(quote.fees, EvmCancelFees(maxFeePerGas: 100, maxPriorityFeePerGas: 3, gasLimit: 21000))
        _ = try await cancel(confirmed: quote.maximumFee).get()
        XCTAssertEqual(node.broadcasts.last?.maxFeePerGas, 100)
        XCTAssertEqual(node.broadcasts.last?.maxPriorityFeePerGas, 3)
    }

    func testLegacyChainCancelRaisesTheGasPrice() async throws {
        node.supportsPriorityFee = false
        _ = try await unresolvedTransfer()
        XCTAssertEqual(node.broadcasts.first?.gasPrice, 100)
        node.gasEstimate = "0x5208"

        let quote = try await quoteCancel().get()

        XCTAssertEqual(quote.fees, EvmCancelFees(maxFeePerGas: 110, maxPriorityFeePerGas: nil, gasLimit: 21000))
        _ = try await cancel(confirmed: quote.maximumFee).get()
        let sent = try XCTUnwrap(node.broadcasts.last)
        XCTAssertFalse(sent.typed)
        XCTAssertEqual(sent.gasPrice, 110)
    }

    func testRollupGasEstimateGetsTwentyPercentMoreAndTheQuoteFollows() async throws {
        _ = try await unresolvedTransfer()
        // Arbitrum counts L1 data in gas: a self-send needs far more than 21000.
        node.gasEstimate = "0x" + String(400_001, radix: 16)

        let quote = try await quoteCancel().get()

        XCTAssertEqual(quote.fees.gasLimit, 480_002)
        XCTAssertEqual(quote.maximumFee, 110 * 480_002)
        _ = try await cancel(confirmed: quote.maximumFee).get()
        XCTAssertEqual(node.broadcasts.last?.gasLimit, 480_002)
    }

    func testFailedGasEstimateSignsNothing() async throws {
        _ = try await unresolvedTransfer()
        node.failGasEstimate = true

        let quoted = await quoteCancel()
        XCTAssertEqual(quoted.error as? PendingSendError, .cancelUnavailable)
        let cancelAttempt = await cancel(confirmed: 1_000_000_000_000)
        XCTAssertEqual(cancelAttempt.error as? PendingSendError, .cancelUnavailable)
        XCTAssertEqual(node.broadcasts.count, 1, "Nothing but the transfer was broadcast")
        XCTAssertEqual(try record()?.cancelHashes, [])
    }

    func testAKnownCopyWithoutFeesOrAFailedLookupSignsNothing() async throws {
        _ = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"

        node.transactionLookup = .withoutFees
        let withoutFees = await cancel(confirmed: 1_000_000_000_000)
        XCTAssertEqual(withoutFees.error as? PendingSendError, .cancelUnavailable)
        node.transactionLookup = .fail
        let failedLookup = await cancel(confirmed: 1_000_000_000_000)
        XCTAssertEqual(failedLookup.error as? PendingSendError, .cancelUnavailable)

        XCTAssertEqual(node.broadcasts.count, 1)
        XCTAssertEqual(try record()?.cancelHashes, [])
    }

    func testAFeeAboveTheConfirmedOneIsRefused() async throws {
        _ = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()

        node.setGasPrice("0xc8")
        let result = await cancel(confirmed: quote.maximumFee)

        XCTAssertEqual(result.error as? PendingSendError, .cancelFeeRose)
        XCTAssertEqual(node.broadcasts.count, 1)
        XCTAssertEqual(try record()?.cancelHashes, [])
    }

    func testNoRecordIsRefusedAndNothingIsAsked() async throws {
        let quoted = await quoteCancel()
        XCTAssertEqual(quoted.error as? PendingSendError, .nothingToCancel)
        let cancelAttempt = await cancel(confirmed: 1_000_000_000_000)
        XCTAssertEqual(cancelAttempt.error as? PendingSendError, .nothingToCancel)

        XCTAssertTrue(node.broadcasts.isEmpty)
        XCTAssertTrue(node.requests.isEmpty, "Without a record the node is not asked anything")
    }

    // MARK: - Resolution

    func testMinedCancelIsReportedOnceThenADifferentSendGoes() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        let cancelHash = try await cancel(confirmed: quote.maximumFee).get()
        XCTAssertEqual(try record()?.hash, original)
        XCTAssertEqual(try record()?.cancelHashes, [cancelHash], "A returned hash keeps the record")

        // Until one of them is mined, nothing else goes, and the cancelled transfer is not signed again.
        let other = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: false))
        let same = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(same.error as? PendingSendError, .priorSendUnresolved(canReplace: false))
        XCTAssertEqual(node.broadcasts.count, 2)

        node.mineAll()
        XCTAssertEqual(node.landed.map(\.hash), [cancelHash])

        let reported = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(reported.error as? PendingSendError, .priorSendCancelled(hash: cancelHash))
        XCTAssertEqual(node.broadcasts.count, 2, "The report stops this send")
        XCTAssertNotNil(try record(), "It stays until the user has seen the report")
        PendingSendReceipts.seen(hash: cancelHash)
        XCTAssertNil(try record())

        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
        XCTAssertFalse(node.landed.contains { $0.value > 0 }, "The cancelled payment never moved funds")
    }

    func testOriginalMinedInsteadOfTheCancelIsReportedAsGoneThrough() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        node.plan(.acceptAndLoseReply)
        _ = await cancel(confirmed: quote.maximumFee)

        // Another node kept and mined the transfer.
        node.mine(hash: original)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertEqual(next.error as? PendingSendError, .priorSendSucceeded(hash: original))
        XCTAssertEqual(node.landed.map(\.hash), [original])
        XCTAssertNotNil(try record(), "It stays until the user has seen the report")
        PendingSendReceipts.seen(hash: original)
        XCTAssertNil(try record())
    }

    /// The payment was mined, but the node asked for its receipt does not have it: it is too late to cancel, and the
    /// person hears that nobody can tell what became of the payment, not that there is nothing to cancel.
    func testACancelOfASendWhoseNonceIsUsedWithoutAReceiptSaysTheOutcomeIsUnverified() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        node.mineAll()
        node.missingReceiptAnswers = .max

        let quoted = await quoteCancel()
        XCTAssertEqual(quoted.error as? PendingSendError, .priorSendUnverified(hash: original))
        let cancelAttempt = await cancel(confirmed: quote.maximumFee)
        XCTAssertEqual(cancelAttempt.error as? PendingSendError, .priorSendUnverified(hash: original))
        XCTAssertEqual(node.broadcasts.count, 1, "No cancel was signed")
        XCTAssertNotNil(try record(), "It stays until the user has seen that")

        // Nobody saw it, and now the receipt is there.
        node.missingReceiptAnswers = 0
        let next = await submit(EthereumTransferFixture.transfer(amount: 500))
        XCTAssertEqual(next.error as? PendingSendError, .priorSendSucceeded(hash: original))
        XCTAssertEqual(node.landed.map(\.hash), [original])

        node.missingReceiptAnswers = .max
        PendingSendReceipts.seen(hash: original)
        let nothingLeft = await quoteCancel()
        XCTAssertEqual(nothingLeft.error as? PendingSendError, .nothingToCancel)
    }

    /// The cancel and its quote read a missing receipt again, too.
    func testACancelOfASendWhoseReceiptIsMissingAtFirstSaysThatItWentThrough() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        node.mineAll()

        node.missingReceiptAnswers = 3
        let quoted = await quoteCancel()
        XCTAssertEqual(quoted.error as? PendingSendError, .priorSendSucceeded(hash: original))
        node.missingReceiptAnswers = 3
        let cancelAttempt = await cancel(confirmed: quote.maximumFee)
        XCTAssertEqual(cancelAttempt.error as? PendingSendError, .priorSendSucceeded(hash: original))

        XCTAssertEqual(node.receiptWaits, [2, 2, 2, 2, 2, 2])
        XCTAssertEqual(node.broadcasts.count, 1, "No cancel was signed")
    }

    /// Which of the two was mined is as unknown as whether one of them was.
    func testAUsedNonceAfterACancelWithoutAReceiptStopsTheNextSend() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        _ = try await cancel(confirmed: quote.maximumFee).get()
        node.mine(hash: original)
        node.missingReceiptAnswers = .max

        let next = await submit(EthereumTransferFixture.transfer(amount: 500))

        XCTAssertEqual(next.error as? PendingSendError, .priorSendUnverified(hash: original))
        XCTAssertEqual(node.broadcasts.count, 2, "The transfer and its cancel")
        XCTAssertEqual(node.landed.map(\.hash), [original])
    }

    /// A cancel takes the payment's nonce, so behind a nonce that nobody uses it can't be mined either.
    func testACancelBehindANonceNobodyUsedHoldsTheAccountForADayAndNoLonger() async throws {
        node.waitingElsewhere = 1
        let original = try await unresolvedTransfer()
        node.waitingElsewhere = 0
        node.dropPool()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()
        XCTAssertEqual(quote.nonce, 8)
        _ = try await cancel(confirmed: quote.maximumFee).get()
        node.dropPool()

        let held = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(held.error as? PendingSendError, .priorSendUnresolved(canReplace: false))

        try EvmPendingSendTestJournal.age(scope, by: 24 * 60 * 60)
        let quoted = await quoteCancel()
        XCTAssertEqual(quoted.error as? PendingSendError, .priorSendUnverified(hash: original))
        let told = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(told.error as? PendingSendError, .priorSendUnverified(hash: original))
        XCTAssertEqual(node.broadcasts.map(\.nonce), [8, 8], "The transfer and its cancel")

        PendingSendReceipts.seen(hash: original)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 7)
    }

    func testUnknownCancelBroadcastKeepsBoth() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        let quote = try await quoteCancel().get()

        node.plan(.acceptAndLoseReply)
        let result = await cancel(confirmed: quote.maximumFee)

        let cancelHash = try XCTUnwrap(node.broadcasts.last?.hash)
        XCTAssertEqual(result.error as? PendingSendError, .outcomeUnknown(hash: cancelHash))
        let stored = try XCTUnwrap(record())
        XCTAssertEqual(stored.hash, original)
        XCTAssertEqual(stored.cancelHashes, [cancelHash])
    }

    func testRefusedIdenticalCancelKeepsTheEarlierCancelHash() async throws {
        _ = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        node.dropPool()
        node.plan(.acceptAndLoseReply)
        let first = try await quoteCancel().get()
        _ = await cancel(confirmed: first.maximumFee)
        let cancelHash = try XCTUnwrap(node.broadcasts.last?.hash)

        // The node forgot both; the same fees sign the same cancel, and the node refuses it.
        node.dropPool()
        node.plan(.refuse(code: -32000, message: "replacement transaction underpriced"))
        let second = try await quoteCancel().get()
        XCTAssertEqual(second, first)
        let refused = await cancel(confirmed: second.maximumFee)

        XCTAssertNotNil(refused.error as? RPCResponse<EthereumData>.Error)
        XCTAssertEqual(node.broadcasts.last?.hash, cancelHash)
        XCTAssertEqual(try record()?.cancelHashes, [cancelHash], "An already-broadcast cancel stays recorded")

        node.mine(hash: cancelHash)
        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(next.error as? PendingSendError, .priorSendCancelled(hash: cancelHash))
    }

    func testRefusedNewCancelIsForgottenAndEarlierHashesStay() async throws {
        let original = try await unresolvedTransfer()
        node.gasEstimate = "0x5208"
        node.plan(.acceptAndLoseReply)
        let first = try await quoteCancel().get()
        _ = await cancel(confirmed: first.maximumFee)
        let firstCancel = try XCTUnwrap(node.broadcasts.last?.hash)

        // The node knows the first cancel (110, 4): the second is priced above it, and refused.
        let quote = try await quoteCancel().get()
        XCTAssertEqual(quote.fees, EvmCancelFees(maxFeePerGas: 121, maxPriorityFeePerGas: 5, gasLimit: 21000))
        node.plan(.refuse(code: -32000, message: "insufficient funds for gas * price + value"))
        _ = await cancel(confirmed: quote.maximumFee)

        XCTAssertNotEqual(node.broadcasts.last?.hash, firstCancel)
        let stored = try XCTUnwrap(record())
        XCTAssertEqual(stored.hash, original)
        XCTAssertEqual(stored.cancelHashes, [firstCancel])
    }

    func testNftTransferCanBeCancelledThroughTheSameRecord() async throws {
        let nftService = EthereumNftTransferService(
            ws: Web3(provider: node).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false),
            logger: nil
        )
        let nft = NFT(
            chain: EthereumTransferFixture.chain(), tokenId: "0x05", title: "Test", description: nil,
            smartContract: "0x" + String(repeating: "44", count: 20), metadata: nil, mediaThumbnail: nil, media: nil,
            tokenType: .erc721, collectionName: nil, collection: nil
        )
        node.plan(.acceptAndLoseReply)
        _ = try? await nftService.submit(transfer: NftTransfer(nft: nft, receiver: EthereumTransferFixture.receiver, value: 1))
        node.gasEstimate = "0x5208"

        let quote = try await nftService.quoteEarlierPaymentCancel(chainId: "11155111")
        let cancelHash = try await nftService.cancelEarlierPayment(
            chainId: "11155111",
            confirmedMaximumFee: quote.maximumFee
        )
        node.mineAll()

        let next = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(next.error as? PendingSendError, .priorSendCancelled(hash: cancelHash))
        XCTAssertEqual(node.landed.map(\.hash), [cancelHash])
    }

    // MARK: - Helpers

    private var scope: String {
        PendingSendJournals.evmScope(chainId: "11155111", sender: key.address.hex(eip55: false))
    }

    private func record() throws -> EvmPendingSendRecord? {
        try PendingSendJournals.evm.record(for: scope)
    }

    private struct Outcome {
        let hash: String?
        let error: Error?
    }

    private func service() -> EthereumTransferService {
        EthereumTransferService(
            ws: Web3(provider: node).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false),
            receiptReads: node.receiptReads
        )
    }

    /// A native transfer of 500 whose reply was lost: it sits in the pool at nonce 7 and holds the account.
    private func unresolvedTransfer() async throws -> String {
        node.plan(.acceptAndLoseReply)
        let first = await submit(EthereumTransferFixture.transfer(amount: 500))
        let hash = try XCTUnwrap(node.broadcasts.first?.hash)
        XCTAssertEqual(first.error as? PendingSendError, .outcomeUnknown(hash: hash))
        let other = await submit(EthereumTransferFixture.transfer(amount: 600))
        XCTAssertEqual(other.error as? PendingSendError, .priorSendUnresolved(canReplace: true), "The hold")
        return hash
    }

    private func submit(_ transfer: Transfer) async -> Outcome {
        do {
            return try Outcome(hash: await service().submit(transfer: transfer), error: nil)
        } catch {
            return Outcome(hash: nil, error: error)
        }
    }

    private func quoteCancel() async -> Result<EvmCancelQuote, Error> {
        do {
            return try .success(await service().quoteEarlierPaymentCancel(chainId: "11155111"))
        } catch {
            return .failure(error)
        }
    }

    private func cancel(confirmed: BigUInt) async -> Result<String, Error> {
        do {
            return try .success(await service().cancelEarlierPayment(chainId: "11155111", confirmedMaximumFee: confirmed))
        } catch {
            return .failure(error)
        }
    }
}

private extension Result {
    var error: Failure? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}

/// The pure decisions: whether a record can be cancelled, how the cancel is priced, and how records with cancels
/// are settled and stored.
final class EvmCancelGateTests: XCTestCase {
    private let intent = EvmSendIntent(to: "0x" + String(repeating: "aa", count: 20), value: "1000", data: "0x")
    private let recordedAt = Date(timeIntervalSince1970: 1_766_000_000)

    private func record(cancels: [String] = []) -> EvmPendingSendRecord {
        EvmPendingSendRecord(
            hash: "0xh7", nonce: 7, intent: intent, recordedAt: recordedAt, earlierHashes: ["0xe7"],
            cancelHashes: cancels
        )
    }

    func testCancelDecisionFollowsTheRecordAndTheChain() {
        XCTAssertEqual(EvmPendingSendGate.decideCancel(record: nil, latestNonce: .value(7), receipt: .notFound), .noRecord)
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(record: record(), latestNonce: .value(7), receipt: .notFound),
            .cancel(nonce: 7)
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(
                record: record(cancels: ["0xc7"]), latestNonce: .value(6), receipt: .notFound, now: recordedAt
            ),
            .cancel(nonce: 7),
            "A recorded cancel can be priced again"
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(
                record: record(cancels: ["0xc7"]), latestNonce: .value(6), receipt: .notFound,
                now: recordedAt.addingTimeInterval(EvmPendingSendGate.nonceGapHold)
            ),
            .priorSendUnverified(hash: "0xh7"),
            "A day behind an unused nonce ends the hold"
        )
        let unverified = EvmPendingSendGate.decideCancel(record: record(), latestNonce: .value(8), receipt: .notFound)
        XCTAssertEqual(unverified, .priorSendUnverified(hash: "0xh7"))
        XCTAssertFalse(unverified.clearsRecord, "It stays until the user has seen that")
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(
                record: record(), latestNonce: .value(8), receipt: .found(hash: "0xe7", succeeded: true)
            ),
            .priorSendSucceeded(hash: "0xe7")
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(
                record: record(cancels: ["0xc7"]), latestNonce: .value(8), receipt: .found(hash: "0xc7", succeeded: true)
            ),
            .priorSendCancelled(hash: "0xc7")
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(
                record: record(), latestNonce: .value(8), receipt: .found(hash: "0xh7", succeeded: false)
            ),
            .nothingToCancel
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(record: record(), latestNonce: .failed, receipt: .notFound),
            .refuseLookupFailed
        )
        XCTAssertEqual(
            EvmPendingSendGate.decideCancel(record: record(), latestNonce: .value(7), receipt: .failed),
            .refuseLookupFailed
        )
    }

    func testARecordedCancelChangesWhatTheNextSendFinds() {
        let cancelled = record(cancels: ["0xc7"])
        let other = EvmSendIntent(to: "0x" + String(repeating: "bb", count: 20), value: "1", data: "0x")

        let mined = EvmPendingSendGate.decide(
            record: cancelled, intent: other, latestNonce: .value(8), receipt: .found(hash: "0xc7", succeeded: true)
        )
        XCTAssertEqual(mined, .priorSendCancelled(hash: "0xc7"))
        XCTAssertFalse(mined.clearsRecord, "It stays until the user has seen that the payment was cancelled")
        XCTAssertTrue(mined.stopsSend)

        // The transfer the person cancelled is not signed again, even as the same intent.
        for candidate in [intent, other] {
            let pending = EvmPendingSendGate.decide(
                record: cancelled, intent: candidate, latestNonce: .value(7), receipt: .notFound
            )
            XCTAssertEqual(pending, .refuseCancelPending)
            XCTAssertFalse(pending.clearsRecord)
            XCTAssertTrue(pending.stopsSend)
        }

        XCTAssertEqual(
            EvmPendingSendGate.decide(
                record: cancelled, intent: other, latestNonce: .value(8), receipt: .found(hash: "0xh7", succeeded: true)
            ),
            .priorSendSucceeded(hash: "0xh7")
        )
        XCTAssertEqual(
            EvmPendingSendGate.decide(record: cancelled, intent: other, latestNonce: .value(8), receipt: .notFound),
            .priorSendUnverified(hash: "0xh7")
        )
        XCTAssertEqual(cancelled.allHashes, ["0xh7", "0xe7", "0xc7"])
    }

    func testPricingRoundsUpAndKeepsAtLeastTheEstimate() {
        XCTAssertEqual(EvmCancelPricing.bumped(BigUInt(100)), 110)
        XCTAssertEqual(EvmCancelPricing.bumped(BigUInt(3)), 4)
        XCTAssertEqual(EvmCancelPricing.bumped(BigUInt(1)), 2)
        XCTAssertEqual(EvmCancelPricing.gasLimit(estimate: BigUInt(20000)), 21000)
        XCTAssertEqual(EvmCancelPricing.gasLimit(estimate: BigUInt(21000)), 21000)
        XCTAssertEqual(EvmCancelPricing.gasLimit(estimate: BigUInt(21001)), 25202)
        XCTAssertEqual(EvmCancelPricing.gasLimit(estimate: BigUInt(400_001)), 480_002)

        let known: [EvmCopyFeeLookup<BigUInt>] = [
            .unknown,
            .known(gasPrice: 90, maxFeePerGas: 90, maxPriorityFeePerGas: 2),
            .known(gasPrice: 80, maxFeePerGas: nil, maxPriorityFeePerGas: nil)
        ]
        // Highest fee cap 90, highest tip 80 (a legacy copy's gas price is its tip): both raised by 10%.
        XCTAssertEqual(
            EvmCancelPricing.decide(
                copies: known, estimate: EvmFeeEstimate(gasPrice: 50, priorityFee: 1), gasEstimate: .value(21000)
            ),
            .sign(EvmCancelFees(maxFeePerGas: 99, maxPriorityFeePerGas: 88, gasLimit: 21000))
        )
        // A current estimate above the bump wins.
        XCTAssertEqual(
            EvmCancelPricing.decide(
                copies: known, estimate: EvmFeeEstimate(gasPrice: 500, priorityFee: 200), gasEstimate: .value(21000)
            ),
            .sign(EvmCancelFees(maxFeePerGas: 500, maxPriorityFeePerGas: 200, gasLimit: 21000))
        )
        XCTAssertEqual(
            EvmCancelPricing.decide(
                copies: known, estimate: EvmFeeEstimate(gasPrice: 50, priorityFee: nil), gasEstimate: .value(21000)
            ),
            .sign(EvmCancelFees(maxFeePerGas: 99, maxPriorityFeePerGas: nil, gasLimit: 21000))
        )
    }

    func testPricingRefusesWithoutEveryAnswer() {
        let estimate = EvmFeeEstimate<BigUInt>(gasPrice: 100, priorityFee: 3)
        XCTAssertEqual(
            EvmCancelPricing.decide(copies: [.unknown, .failed], estimate: estimate, gasEstimate: .value(21000)),
            .refuseCopyLookupFailed
        )
        XCTAssertEqual(
            EvmCancelPricing.decide(
                copies: [.known(gasPrice: nil, maxFeePerGas: nil, maxPriorityFeePerGas: nil)],
                estimate: estimate,
                gasEstimate: .value(21000)
            ),
            .refuseCopyWithoutFees
        )
        XCTAssertEqual(
            EvmCancelPricing.decide(copies: [.unknown], estimate: estimate, gasEstimate: .failed),
            .refuseGasEstimateFailed
        )
        let fees = EvmCancelFees<BigUInt>(maxFeePerGas: 110, maxPriorityFeePerGas: 4, gasLimit: 21000)
        XCTAssertFalse(EvmCancelPricing.exceedsConfirmed(fees, confirmedMaximumFee: 2_310_000))
        XCTAssertTrue(EvmCancelPricing.exceedsConfirmed(fees, confirmedMaximumFee: 2_309_999))
    }

    // MARK: - Stored records

    func testRecordsWrittenBeforeCancelsLoadAndAreWrittenTheSameWay() throws {
        let (journal, defaults, key) = makeJournal()
        let address = "0x" + String(repeating: "aa", count: 20)
        let scope = "evm:11155111:" + address
        // What 0b21c8574 writes: sorted keys, milliseconds, no cancels.
        let written = #"{"\#(scope)":{"earlierHashes":["0xe7"],"hash":"0xh7","intent":{"data":"0x","to":"\#(address)","#
            + #""value":"1000"},"nonce":7,"recordedAt":1766000000000}}"#
        defaults.set(Data(written.utf8), forKey: key)

        let loaded = try XCTUnwrap(journal.record(for: scope))
        XCTAssertEqual(loaded.hash, "0xh7")
        XCTAssertEqual(loaded.earlierHashes, ["0xe7"])
        XCTAssertEqual(loaded.cancelHashes, [])
        XCTAssertEqual(loaded.intent, intent)

        try journal.save(loaded, for: scope)
        let rewritten = try XCTUnwrap(defaults.data(forKey: key))
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: rewritten) as? NSDictionary,
            try JSONSerialization.jsonObject(with: Data(written.utf8)) as? NSDictionary,
            "A record without cancels is written as before, so an older build still reads it"
        )
    }

    func testCancelsAreStoredAndReadBack() throws {
        let (journal, defaults, key) = makeJournal()
        let scope = "evm:1:0x" + String(repeating: "aa", count: 20)

        try journal.save(record().addingCancel("0xc7").addingCancel("0xc7").addingCancel("0xh7"), for: scope)

        XCTAssertEqual(try journal.record(for: scope)?.cancelHashes, ["0xc7"])
        let stored = try XCTUnwrap(defaults.data(forKey: key))
        XCTAssertTrue(String(decoding: stored, as: UTF8.self).contains(#""cancelHashes":["0xc7"]"#))
    }

    private func makeJournal() -> (PendingSendJournal<EvmPendingSendRecord>, UserDefaults, String) {
        let suite = "EvmCancelGateTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let key = "evm.pending_send_journal.v1"
        return (PendingSendJournal<EvmPendingSendRecord>(key: key, userDefaults: defaults), defaults, key)
    }
}

/// "Cancel earlier payment" on the token and NFT send confirm screens.
final class EvmEarlierPaymentCancelPresenterTests: XCTestCase {
    private let quote = EvmCancelQuote(
        nonce: 7,
        fees: EvmCancelFees(maxFeePerGas: 110, maxPriorityFeePerGas: 4, gasLimit: 21000)
    )
    private let cancelHash = "0x" + String(repeating: "c7", count: 32)

    func testUnresolvedEvmPaymentCanBeCancelledAfterConfirmationAndAuthorization() throws {
        let interactor = CovHSendConfirmCancellingInteractor(wallet: AccountGenerator.generateMetaAccount())
        let fixture = CovHSendConfirmPresenterFixture(chainAsset: evmChainAsset(), interactor: interactor)
        interactor.quoteResult = .success(quote)
        interactor.cancelResult = .success(cancelHash)

        fixture.presenter.didTransfer(result: .failure(PendingSendError.priorSendUnresolved(canReplace: true)))

        let unresolved = try XCTUnwrap(fixture.wireframe.sheets.last)
        XCTAssertEqual(unresolved.actions.map(\.title), ["Cancel earlier payment"])
        unresolved.actions[0].handler?()
        unresolved.dismissCompletion?()
        XCTAssertEqual(interactor.quotes, 1)
        XCTAssertEqual(fixture.authorizer.requests, 0, "Nothing is authorized before the fee is confirmed")

        let confirmation = try XCTUnwrap(fixture.wireframe.sheets.last)
        XCTAssertEqual(confirmation.title, "Cancel earlier payment?")
        XCTAssertTrue(confirmation.message?.contains("network fee") == true)
        XCTAssertTrue(confirmation.message?.contains("has not gone through") == true)
        XCTAssertTrue(interactor.cancels.isEmpty)
        confirmation.actions[0].handler?()
        confirmation.dismissCompletion?()

        XCTAssertEqual(fixture.authorizer.requests, 1)
        XCTAssertEqual(interactor.cancels, [quote.maximumFee], "The confirmed maximum fee goes with the cancel")
        let sent = try XCTUnwrap(fixture.wireframe.sheets.last)
        XCTAssertEqual(sent.title, "Cancellation sent")
        XCTAssertTrue(sent.message?.contains(cancelHash) == true)
        XCTAssertTrue(fixture.wireframe.completed.isEmpty)
    }

    func testClosingTheConfirmationOrDenyingAuthorizationSendsNothing() throws {
        let interactor = CovHSendConfirmCancellingInteractor(wallet: AccountGenerator.generateMetaAccount())
        let fixture = CovHSendConfirmPresenterFixture(chainAsset: evmChainAsset(), interactor: interactor)
        interactor.quoteResult = .success(quote)

        fixture.presenter.didTransfer(result: .failure(PendingSendError.priorSendUnresolved(canReplace: false)))
        try chooseCancel(on: XCTUnwrap(fixture.wireframe.sheets.last))
        try XCTUnwrap(fixture.wireframe.sheets.last).dismissCompletion?()
        XCTAssertTrue(interactor.cancels.isEmpty)

        fixture.authorizer.granted = false
        fixture.presenter.didTransfer(result: .failure(PendingSendError.priorSendUnresolved(canReplace: false)))
        try chooseCancel(on: XCTUnwrap(fixture.wireframe.sheets.last))
        try chooseCancel(on: XCTUnwrap(fixture.wireframe.sheets.last))
        XCTAssertEqual(fixture.authorizer.requests, 1)
        XCTAssertTrue(interactor.cancels.isEmpty)
    }

    func testCancelIsOfferedOnlyForAnUnresolvedEvmPayment() throws {
        let interactor = CovHSendConfirmCancellingInteractor(wallet: AccountGenerator.generateMetaAccount())
        let substrate = CovHSendConfirmPresenterFixture(
            chainAsset: CovHSendFixtures.chainAsset(chainName: "Covh", assetUtility: true),
            interactor: interactor
        )
        substrate.presenter.didTransfer(result: .failure(PendingSendError.priorSendUnresolved(canReplace: false)))
        XCTAssertEqual(try XCTUnwrap(substrate.wireframe.sheets.last).actions.count, 0)

        let evm = CovHSendConfirmPresenterFixture(chainAsset: evmChainAsset(), interactor: interactor)
        evm.presenter.didTransfer(result: .failure(PendingSendError.priorSendCheckFailed))
        XCTAssertEqual(try XCTUnwrap(evm.wireframe.sheets.last).actions.count, 0)
    }

    func testNftScreenOffersTheCancelAndSendsTheConfirmedFee() throws {
        let interactor = CovHNftCancellingInteractor()
        interactor.quoteResult = .success(quote)
        interactor.cancelResult = .success(cancelHash)
        let router = CovHNftConfirmRouterSpy()
        let authorizer = CovHNftAuthorizerStub()
        let view = CovHNftConfirmViewSpy()
        let chain = CovHNftFixtures.chain(ethereum: true)
        let presenter = NftSendConfirmPresenter(
            interactor: interactor,
            router: router,
            localizationManager: LocalizationManager.shared,
            scamInfo: nil,
            receiverAddress: "receiver",
            wallet: CovHNftFixtures.wallet(),
            accountViewModelFactory: CovHNftAccountViewModelFactoryStub(),
            nft: CovHNftFixtures.nft(chain: chain, thumbnail: nil, collectionName: nil),
            logger: nil,
            nftViewModelFactory: NftSendConfirmViewModelFactory(),
            dataValidatingFactory: SendDataValidatingFactory(presentable: router),
            submissionAuthorizer: authorizer
        )
        presenter.didLoad(view: view)

        presenter.didTransfer(result: .failure(PendingSendError.priorSendUnresolved(canReplace: true)))
        let unresolved = try XCTUnwrap(router.sheets.last)
        XCTAssertEqual(unresolved.actions.map(\.title), ["Cancel earlier payment"])
        try chooseCancel(on: unresolved)
        try chooseCancel(on: XCTUnwrap(router.sheets.last))

        XCTAssertEqual(authorizer.requests, 1)
        XCTAssertEqual(interactor.cancels, [quote.maximumFee])
        XCTAssertEqual(router.sheets.last?.title, "Cancellation sent")
    }

    private func chooseCancel(on sheet: SheetAlertPresentableViewModel) throws {
        try XCTUnwrap(sheet.actions.first).handler?()
        sheet.dismissCompletion?()
    }

    private func evmChainAsset() -> ChainAsset {
        let asset = CovHSendFixtures.asset(id: "evm-\(UUID().uuidString)", symbol: "ETH", utility: true, precision: 18)
        return ChainAsset(chain: CovHSendFixtures.chain(name: "Covh EVM", assets: [asset], options: [.ethereum]), asset: asset)
    }
}

/// Answers at once, on the calling (main) thread.
final class CovHSendConfirmCancellingInteractor: CovHSendConfirmStubInteractor, EvmEarlierPaymentCancelInteracting {
    var quoteResult: Result<EvmCancelQuote, Error> = .failure(PendingSendError.nothingToCancel)
    var cancelResult: Result<String, Error> = .failure(PendingSendError.nothingToCancel)
    private(set) var quotes = 0
    private(set) var cancels: [BigUInt] = []

    func quoteEarlierPaymentCancel(completion: @escaping (Result<EvmCancelQuote, Error>) -> Void) {
        quotes += 1
        completion(quoteResult)
    }

    func cancelEarlierPayment(confirmedMaximumFee: BigUInt, completion: @escaping (Result<String, Error>) -> Void) {
        cancels.append(confirmedMaximumFee)
        completion(cancelResult)
    }
}

final class CovHNftCancellingInteractor: NftSendConfirmInteractorInput, EvmEarlierPaymentCancelInteracting {
    var quoteResult: Result<EvmCancelQuote, Error> = .failure(PendingSendError.nothingToCancel)
    var cancelResult: Result<String, Error> = .failure(PendingSendError.nothingToCancel)
    private(set) var cancels: [BigUInt] = []

    func setup(with _: NftSendConfirmInteractorOutput) {}
    func estimateFee(for _: NFT, address _: String?) {}
    func submitExtrinsic(nft _: NFT, receiverAddress _: String) {}

    func quoteEarlierPaymentCancel(completion: @escaping (Result<EvmCancelQuote, Error>) -> Void) {
        completion(quoteResult)
    }

    func cancelEarlierPayment(confirmedMaximumFee: BigUInt, completion: @escaping (Result<String, Error>) -> Void) {
        cancels.append(confirmedMaximumFee)
        completion(cancelResult)
    }
}
