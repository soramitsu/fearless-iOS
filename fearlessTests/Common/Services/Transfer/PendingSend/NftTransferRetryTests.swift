import BigInt
import SSFModels
import Web3
import XCTest
@testable import fearless

/// An ERC-1155 transfer always moves one copy. A holder of several copies whose first transfer timed out, and who
/// confirmed again, used to send a second copy at the next pending nonce: the retry paid twice.
final class NftTransferRetryTests: XCTestCase {
    private var node: EvmRetryNode!
    private var key: EthereumPrivateKey!
    private let contract = "0x" + String(repeating: "44", count: 20)

    override func setUpWithError() throws {
        try super.setUpWithError()
        EvmPendingSendTestJournal.reset()
        node = EvmRetryNode()
        // A public scalar test vector; the node is in memory.
        key = try EthereumPrivateKey(privateKey: Array(repeating: 0, count: 31) + [11])
    }

    override func tearDown() {
        EvmPendingSendTestJournal.reset()
        super.tearDown()
    }

    func testTimedOutErc1155TransferIsReportedWithItsHashAndConfirmingAgainSendsNoSecondCopy() async throws {
        node.plan(.acceptAndLoseReply)
        let first = await submit(nft(.erc1155))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        XCTAssertEqual(first as? PendingSendError, .outcomeUnknown(hash: firstHash))

        _ = await submit(nft(.erc1155))
        node.mineAll()

        XCTAssertEqual(node.landed.count, 1, "Only one copy may move")
        XCTAssertEqual(Set(node.broadcasts.map(\.nonce)), [7])
        XCTAssertEqual(Set(node.broadcasts.map(\.to)), [contract])
    }

    func testEarlierNftTransferThatWentThroughIsReportedAndStopsTheNextOne() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(nft(.erc1155))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        let retry = await submit(nft(.erc1155))

        XCTAssertEqual(retry as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testAUsedNonceWithoutAReceiptStopsTheSecondCopy() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(nft(.erc1155))
        let firstHash = try XCTUnwrap(node.broadcasts.first?.hash)
        node.mineAll()

        node.missingReceiptAnswers = 4
        let unverified = await submit(nft(.erc1155))
        XCTAssertEqual(unverified as? PendingSendError, .priorSendUnverified(hash: firstHash))
        node.missingReceiptAnswers = 3
        let told = await submit(nft(.erc1155))
        XCTAssertEqual(told as? PendingSendError, .priorSendSucceeded(hash: firstHash))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testAnotherNftWhileTheEarlierIsUnresolvedIsRefused() async {
        node.plan(.acceptAndLoseReply)
        _ = await submit(nft(.erc721, token: "0x01"))

        let other = await submit(nft(.erc721, token: "0x02"))

        XCTAssertEqual(other as? PendingSendError, .priorSendUnresolved(canReplace: true))
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testNftAndTokenTransfersShareOneGatePerSender() async throws {
        node.plan(.acceptAndLoseReply)
        _ = await submit(nft(.erc1155))

        let service = EthereumTransferService(
            ws: Web3(provider: node).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false)
        )
        do {
            _ = try await service.submit(transfer: EthereumTransferFixture.transfer(amount: 5))
            XCTFail("A token transfer must wait for the unresolved NFT transfer")
        } catch {
            XCTAssertEqual(error as? PendingSendError, .priorSendUnresolved(canReplace: true))
        }
        XCTAssertEqual(node.broadcasts.count, 1)
    }

    func testANftTransferIsHeldUntilItsReceiptWasSeen() async throws {
        let error = await submit(nft(.erc1155))

        XCTAssertNil(error)
        XCTAssertEqual(node.broadcasts.count, 1)
        let scope = PendingSendJournals.evmScope(chainId: "11155111", sender: key.address.hex(eip55: false))
        let hash = try XCTUnwrap(node.broadcasts.first?.hash)
        XCTAssertEqual(try PendingSendJournals.evm.record(for: scope)?.hash, hash)
        PendingSendReceipts.seen(hash: hash)
        XCTAssertNil(try PendingSendJournals.evm.record(for: scope))
    }

    // MARK: - Helpers

    private func nft(_ type: NFTTokenType, token: String = "0x05") -> NftTransfer {
        let nft = NFT(
            chain: EthereumTransferFixture.chain(), tokenId: token, title: "Test", description: nil,
            smartContract: contract, metadata: nil, mediaThumbnail: nil, media: nil, tokenType: type,
            collectionName: nil, collection: nil
        )
        return NftTransfer(nft: nft, receiver: EthereumTransferFixture.receiver, value: 1)
    }

    /// A new service each time, as each NFT send screen makes one. Returns the error, or nil when a hash came back.
    private func submit(_ transfer: NftTransfer) async -> Error? {
        let service = EthereumNftTransferService(
            ws: Web3(provider: node).eth,
            privateKey: key,
            senderAddress: key.address.hex(eip55: false),
            logger: nil,
            receiptReads: node.receiptReads
        )
        do {
            _ = try await service.submit(transfer: transfer)
            return nil
        } catch {
            return error
        }
    }
}
