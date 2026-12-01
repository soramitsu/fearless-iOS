import XCTest
import Web3
import FearlessWalletConnect
@testable import fearless

@MainActor
final class EthereumTransferWalletConnectTests: EthereumTransferTestCase {
    func testOfflineTypedSigningUsesDecimalChainIdentifierWithoutRpc() throws {
        let context = try fixture()
        let raw = try context.service.sign(quote: context.reviewedQuote(for: context.transaction(), chain: EthereumTransferFixture.chain()))
        let signed = try EthereumTransferEnvelope(hex: raw.hex())
        XCTAssertEqual(try signed.chainId(), 11_155_111)
        XCTAssertEqual(try signed.signer(), context.sender)
        XCTAssertEqual(signed.data, [0xDE, 0xAD])
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testOfflineLegacySigningUsesTheReviewedDecimalReplayDomain() throws {
        let context = try fixture()
        var transaction = try context.transaction()
        transaction.transactionType = .legacy
        let raw = try context.service.sign(quote: context.reviewedQuote(for: transaction, chain: EthereumTransferFixture.chain("137")))
        let signed = try EthereumTransferEnvelope(hex: raw.hex())
        XCTAssertFalse(signed.typed)
        XCTAssertEqual(try signed.chainId(), 137)
        XCTAssertEqual(signed.value, 12345)
    }

    func testOfflineSigningCurrentAccountPreservesExactTransactionFields() throws {
        let context = try fixture()
        let raw = try context.service.sign(quote: context.reviewedQuote(for: context.transaction(), chain: EthereumTransferFixture.chain("1")))
        let signed = try EthereumTransferEnvelope(hex: raw.hex())
        XCTAssertEqual(try signed.signer(), context.sender)
        XCTAssertEqual(signed.nonce, 7)
        XCTAssertEqual(signed.gasLimit, 21000)
        XCTAssertEqual(try signed.number(2), 3)
        XCTAssertEqual(try signed.number(3), 100)
        XCTAssertEqual(try signed.destination(), EthereumTransferFixture.receiver)
    }

    func testOfflineSigningRejectsForeignRequestedSender() throws {
        let context = try fixture()
        var transaction = try context.transaction()
        transaction.from = try EthereumAddress(hex: EthereumTransferFixture.receiver, eip55: false)
        XCTAssertThrowsError(try context.service.sign(quote: context.reviewedQuote(for: transaction, chain: EthereumTransferFixture.chain("1"))))
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testCurrentAccountSendPreservesRecipientValueAndData() async throws {
        let context = try fixture()
        let hash = try await context.service.send(quote: context.reviewedQuote(for: context.transaction(), chain: EthereumTransferFixture.chain()))
        XCTAssertEqual(hash.hex(), EthereumTransferFixture.hash)
        let signed = try context.broadcast()
        XCTAssertEqual(try signed.signer(), context.sender)
        XCTAssertEqual(try signed.chainId(), 11_155_111)
        XCTAssertEqual(signed.value, 12345)
        XCTAssertEqual(signed.data, [0xDE, 0xAD])
        XCTAssertEqual(try signed.destination(), EthereumTransferFixture.receiver)
    }

    func testSendRejectsForeignSenderBeforeNonceAndBroadcast() async throws {
        let context = try fixture()
        var transaction = try context.transaction()
        transaction.from = try EthereumAddress(hex: EthereumTransferFixture.receiver, eip55: false)
        do {
            _ = try await context.service.send(quote: context.reviewedQuote(for: transaction, chain: EthereumTransferFixture.chain()))
            XCTFail("A foreign sender must not be signed by this account")
        } catch TransferServiceError.transferFailed {
            XCTAssertTrue(context.provider.requests.isEmpty)
        }
        XCTAssertTrue(context.provider.requests.allSatisfy { $0.method != "eth_sendRawTransaction" })
    }

    func testMissingSenderFailsBeforeAnyRpc() throws {
        let request = AnyCodable([["to": EthereumTransferFixture.receiver]])
        XCTAssertThrowsError(try WalletConnectEthereumTransactionParams(params: request))
    }

    func testAccessListCannotBeDroppedDuringReview() throws {
        let context = try fixture()
        let fields: [String: FearlessWalletConnect.JSONValue] = [
            "from": .string(context.sender), "to": .string(EthereumTransferFixture.receiver),
            "accessList": .array([.object(["address": .string(EthereumTransferFixture.contract), "storageKeys": .array([])])])
        ]
        let params = AnyCodable(json: .array([.object(fields)]))
        XCTAssertThrowsError(try WalletConnectEthereumTransactionParams(params: params))
        XCTAssertTrue(context.provider.requests.isEmpty)
    }
}
