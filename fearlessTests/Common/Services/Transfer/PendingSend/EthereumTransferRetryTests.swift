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
        // Reported once, then cleared.
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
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

        // Reported once: a deliberate new transfer goes out at the next nonce.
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
        XCTAssertNil(try PendingSendJournals.evm.record(for: scope))
    }

    func testEarlierSendWhoseNonceWasUsedElsewhereIsClearedAndThisSendContinues() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(EthereumTransferFixture.transfer(amount: 500))
        node.useNextNonceElsewhere()

        let next = await submit(EthereumTransferFixture.transfer(amount: 600))

        XCTAssertNotNil(next.hash)
        XCTAssertEqual(node.broadcasts.last?.nonce, 8)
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

    func testSuccessfulSendLeavesNoRecord() async throws {
        let sent = await submit(EthereumTransferFixture.transfer(amount: 500))

        XCTAssertEqual(sent.hash, node.broadcasts.first?.hash)
        XCTAssertNil(try PendingSendJournals.evm.record(for: scope))
        XCTAssertEqual(node.requests.filter { $0.hasPrefix("eth_getTransactionCount") }, ["eth_getTransactionCount:pending"])
    }

    // MARK: - Helpers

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
            senderAddress: key.address.hex(eip55: false)
        )
        do {
            return try Outcome(hash: await service.submit(transfer: transfer), error: nil)
        } catch {
            return Outcome(hash: nil, error: error)
        }
    }
}
