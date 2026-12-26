import BigInt
import FearlessWalletConnect
import SoraKeystore
import Web3
import XCTest
@testable import fearless

/// An eth_sendTransaction request opened again, or sent again by the dApp after a broadcast that ended without a
/// hash, used to be quoted afresh at the next pending nonce: the earlier transaction and the new one could both be
/// mined, so the person paid twice.
final class WalletConnectSendRetryTests: XCTestCase {
    private typealias Fixtures = WalletConnectTestFixtures

    private var node: EvmRetryNode!
    private var wallet: WalletConnectTestFixtures.EthereumWallet!
    private let recipient = "0x" + String(repeating: "ef", count: 20)

    override func setUpWithError() throws {
        try super.setUpWithError()
        EvmPendingSendTestJournal.reset()
        node = EvmRetryNode()
        wallet = try Fixtures.ethereumWallet(seed: 0x61, keystore: InMemoryKeychain())
    }

    override func tearDown() {
        EvmPendingSendTestJournal.reset()
        super.tearDown()
    }

    func testRequestSentAgainAfterAnUnknownOutcomeIsQuotedAtTheSameNonceAndCannotPayTwice() async throws {
        node.plan(.acceptAndLoseReply)
        let first = try await prepare(value: "0x10")
        let firstOutcome = await send(first)
        XCTAssertEqual(firstOutcome as? PendingSendError, try .outcomeUnknown(hash: XCTUnwrap(node.broadcasts.first?.hash)))

        // The dApp sends the same request again.
        let second = try await prepare(value: "0x10")
        XCTAssertEqual(second.nonce, first.nonce, "The same transaction is quoted at the recorded nonce")
        _ = await send(second)
        node.mineAll()

        XCTAssertEqual(node.landed.count, 1)
        XCTAssertEqual(Set(node.broadcasts.map(\.nonce)), [7])
    }

    func testAnotherRequestWhileTheEarlierIsUnresolvedIsRefusedBeforeConfirmation() async throws {
        node.plan(.acceptAndLoseReply)
        _ = try await send(await prepare(value: "0x10"))

        do {
            _ = try await prepare(value: "0x11")
            XCTFail("Another transaction must wait for the unresolved one")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .priorSendUnresolved(canReplace: true))
            XCTAssertEqual((error as? PendingSendError)?.walletConnectError.code, -32003)
        }
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testRequestAfterTheEarlierWentThroughIsRefusedOnceWithFixedText() async throws {
        node.plan(.acceptAndLoseReply)
        _ = try await send(await prepare(value: "0x10"))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        do {
            _ = try await prepare(value: "0x10")
            XCTFail("The earlier transaction went through")
        } catch {
            let pending = try XCTUnwrap(error as? PendingSendError)
            XCTAssertEqual(pending, .priorSendSucceeded(hash: firstHash))
            XCTAssertFalse(pending.walletConnectError.message.contains("0x"), "The dApp learns no hash")
            XCTAssertFalse(String(describing: pending).contains(firstHash), "Logs carry no hash")
        }

        // Once the user has seen the sheet, a new request is quoted at the next nonce.
        PendingSendReceipts.seen(hash: firstHash)
        let next = try await prepare(value: "0x10")
        XCTAssertEqual(next.nonce, 8)
    }

    /// The app was closed after the node took the transaction and before the dApp heard of it. The dApp asks again.
    func testARequestRepeatedBeforeTheDAppGotTheHashIsToldThatTheFirstWentThrough() async throws {
        let error = try await send(await prepare(value: "0x10"))
        XCTAssertNil(error)
        let hash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        do {
            _ = try await prepare(value: "0x10")
            XCTFail("The first transaction went through")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .priorSendSucceeded(hash: hash))
        }
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    /// The nonce of the first transaction is used, but the node asked has no receipt of it: a dApp's request sent again
    /// must not be quoted at the next nonce, where both would be mined.
    func testARequestAfterAUsedNonceWithoutAReceiptIsStoppedUntilThatWasSeen() async throws {
        node.plan(.acceptAndLoseReply)
        let first = try await prepare(value: "0x10")
        _ = await send(first)
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()
        node.missingReceiptAnswers = .max

        do {
            _ = try await prepare(value: "0x10")
            XCTFail("Whether the first transaction went through is unknown")
        } catch {
            let pending = try XCTUnwrap(error as? PendingSendError)
            XCTAssertEqual(pending, .priorSendUnverified(hash: firstHash))
            XCTAssertEqual(pending.walletConnectError.code, -32003)
            XCTAssertFalse(pending.walletConnectError.message.contains("0x"), "The dApp learns no hash")
        }
        // A request quoted before that passes the same gate when it is signed.
        let quotedEarlier = await send(first)
        XCTAssertEqual(quotedEarlier as? PendingSendError, .priorSendUnverified(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)

        PendingSendReceipts.seen(hash: firstHash)
        let next = try await prepare(value: "0x10")
        XCTAssertEqual(next.nonce, 8)
    }

    func testARequestWhoseEarlierReceiptIsMissingAtFirstIsToldThatItWentThrough() async throws {
        node.plan(.acceptAndLoseReply)
        _ = try await send(await prepare(value: "0x10"))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()
        node.missingReceiptAnswers = 3

        do {
            _ = try await prepare(value: "0x10")
            XCTFail("The first transaction went through")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        }
        XCTAssertEqual(node.receiptWaits, [2, 2, 2])
    }

    func testAQuoteForAnotherNonceCannotReplaceTheRecordedTransaction() async throws {
        node.plan(.acceptAndLoseReply)
        let first = try await prepare(value: "0x10")
        _ = await send(first)

        let stale = WalletConnectEthereumTransactionQuote(
            chainId: first.chainId, from: first.from, to: first.to, value: first.value, data: first.data,
            nonce: first.nonce + 1, gasLimit: first.gasLimit, fee: first.fee, tokenCall: nil
        )
        let outcome = await send(stale)

        XCTAssertEqual(outcome as? PendingSendError, .priorSendUnresolved(canReplace: false))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    // MARK: - Helpers

    private func prepare(value: String) async throws -> WalletConnectEthereumTransactionQuote {
        let blockchain = try Fixtures.ethereumBlockchain()
        let session = try Fixtures.session(approving: [(blockchain, wallet.addressHex)])
        let request = try Fixtures.request(
            method: .ethereumSendTransaction,
            params: "[{\"from\": \"\(wallet.addressHex)\", \"to\": \"\(recipient)\", \"value\": \"\(value)\"}]",
            chain: blockchain
        )
        let node = self.node!
        let preparer = WalletConnectRequestPreparer(
            ethereumPreparer: WalletConnectEthereumRequestPreparer(quotingFactory: { _ in
                WalletConnectEthereumQuoteService(ws: Web3(provider: node).eth)
            }, receiptReads: node.receiptReads),
            polkadotPreparer: WalletConnectPolkadotRequestPreparer(runtime: WalletConnectRuntimeStub())
        )
        let signingRequest = try await preparer.prepare(
            request: request,
            session: session,
            wallets: [wallet.wallet],
            chains: [Fixtures.ethereumChain()]
        )
        guard case let .ethereumTransaction(quote) = signingRequest.content else {
            throw EvmRetryNode.Failure.unexpected("not a transaction")
        }
        return quote
    }

    /// Returns the error, or nil when the node returned a hash.
    private func send(_ quote: WalletConnectEthereumTransactionQuote) async -> Error? {
        let service = EthereumTransferService(
            ws: Web3(provider: node).eth,
            privateKey: wallet.privateKey,
            senderAddress: wallet.addressHex,
            receiptReads: node.receiptReads
        )
        do {
            _ = try await service.send(quote: quote)
            return nil
        } catch {
            return error
        }
    }
}
