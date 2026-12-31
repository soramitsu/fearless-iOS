import Foundation
import TonAPI
import XCTest
@testable import fearless

final class TonEventActionConversionTests: XCTestCase {
    private typealias Fix = TonEventModelFixture

    func testNativeTransferPreservesParticipantsAmountCommentAndStatus() throws {
        var source = Fix.action()
        source.status = .failed
        source.TonTransfer = .init(
            sender: Fix.account(),
            recipient: Fix.account(Fix.peer),
            amount: 9_223_372_036_854_775_000,
            comment: "payment"
        )
        let result = try AccountEventAction(action: source)
        guard case let .tonTransfer(value) = result.type else { return XCTFail("Expected TON transfer") }
        Fix.assertAddress(value.sender.address, equals: Fix.owner)
        Fix.assertAddress(value.recipient.address, equals: Fix.peer)
        XCTAssertEqual(value.amount, 9_223_372_036_854_775_000)
        XCTAssertEqual(value.comment, "payment")
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(result.preview.name, "Action")
    }

    func testContractDeploymentUsesTheDeployedContractAddress() throws {
        var source = Fix.action()
        source.ContractDeploy = .init(address: Fix.contract, interfaces: ["wallet_v4"])
        guard case let .contractDeploy(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected contract deployment")
        }
        Fix.assertAddress(value.address, equals: Fix.contract)
    }

    func testJettonTransferPreservesLargeUnsignedAmountAndTokenMetadata() throws {
        var source = Fix.action()
        source.JettonTransfer = Fix.transfer()
        guard case let .jettonTransfer(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected jetton transfer")
        }
        Fix.assertAddress(value.sender?.address, equals: Fix.owner)
        Fix.assertAddress(value.recipient?.address, equals: Fix.peer)
        Fix.assertAddress(value.senderAddress, equals: Fix.owner)
        Fix.assertAddress(value.recipientAddress, equals: Fix.peer)
        Fix.assertAddress(value.jettonInfo.address, equals: Fix.token)
        XCTAssertEqual(value.amount.description, Fix.hugeAmount)
        XCTAssertEqual(value.jettonInfo.symbol, "JET")
        XCTAssertEqual(value.jettonInfo.fractionDigits, 9)
        XCTAssertEqual(value.comment, "memo")
    }

    func testOptionalJettonParticipantsMayBeMissingOrMalformedWithoutChangingWalletAddresses() throws {
        for participants in [(nil, nil), (Fix.account("malformed"), Fix.account("invalid"))] as
            [(Components.Schemas.AccountAddress?, Components.Schemas.AccountAddress?)] {
            var payload = Fix.transfer(amount: "0")
            payload.sender = participants.0
            payload.recipient = participants.1
            let value = try AccountEventAction.JettonTransfer(jettonTransfer: payload)
            XCTAssertNil(value.sender)
            XCTAssertNil(value.recipient)
            Fix.assertAddress(value.senderAddress, equals: Fix.owner)
            Fix.assertAddress(value.recipientAddress, equals: Fix.peer)
            XCTAssertEqual(value.amount, 0)
        }
    }

    func testNftTransferPreservesPayloadAndOptionalParticipants() throws {
        var source = Fix.action()
        source.NftItemTransfer = .init(
            sender: Fix.account(),
            recipient: Fix.account(Fix.peer),
            nft: Fix.contract,
            comment: "gift",
            payload: "payload"
        )
        guard case let .nftItemTransfer(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected NFT transfer")
        }
        Fix.assertAddress(value.sender?.address, equals: Fix.owner)
        Fix.assertAddress(value.recipient?.address, equals: Fix.peer)
        Fix.assertAddress(value.nftAddress, equals: Fix.contract)
        XCTAssertEqual(value.comment, "gift")
        XCTAssertEqual(value.payload, "payload")
        source.NftItemTransfer?.sender = Fix.account("invalid")
        source.NftItemTransfer?.recipient = nil
        let optional = try AccountEventAction.NFTItemTransfer(nftItemTransfer: XCTUnwrap(source.NftItemTransfer))
        XCTAssertNil(optional.sender)
        XCTAssertNil(optional.recipient)
    }

    func testSubscriptionAndUnsubscriptionKeepTheirDistinctAccountRoles() throws {
        var source = Fix.action()
        source.Subscribe = .init(
            subscriber: Fix.account(),
            subscription: Fix.contract,
            beneficiary: Fix.account(Fix.peer),
            amount: 42,
            initial: true
        )
        guard case let .subscribe(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected subscription")
        }
        Fix.assertAddress(value.subscriber.address, equals: Fix.owner)
        Fix.assertAddress(value.subscriptionAddress, equals: Fix.contract)
        Fix.assertAddress(value.beneficiary.address, equals: Fix.peer)
        XCTAssertEqual(value.amount, 42)
        XCTAssertTrue(value.isInitial)
        source.Subscribe = nil
        source.UnSubscribe = .init(
            subscriber: Fix.account(),
            subscription: Fix.contract,
            beneficiary: Fix.account(Fix.peer)
        )
        guard case let .unsubscribe(cancelled) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected unsubscription")
        }
        Fix.assertAddress(cancelled.subscriber.address, equals: Fix.owner)
        Fix.assertAddress(cancelled.subscriptionAddress, equals: Fix.contract)
        Fix.assertAddress(cancelled.beneficiary.address, equals: Fix.peer)
    }

    func testAuctionBidPreservesLargePriceWithAndWithoutNft() throws {
        for nft in [nil, try Fix.nft()] {
            var source = Fix.action()
            source.AuctionBid = .init(
                auction_type: "auction",
                amount: .init(value: Fix.hugeAmount, token_name: "TON"),
                nft: nft,
                bidder: Fix.account(),
                auction: Fix.account(Fix.peer)
            )
            guard case let .auctionBid(value) = try AccountEventAction(action: source).type else {
                return XCTFail("Expected auction bid")
            }
            XCTAssertEqual(value.auctionType, "auction")
            XCTAssertEqual(value.price.amount.description, Fix.hugeAmount)
            XCTAssertEqual(value.price.tokenName, "TON")
            XCTAssertEqual(value.nft != nil, nft != nil)
            Fix.assertAddress(value.bidder.address, equals: Fix.owner)
            Fix.assertAddress(value.auction.address, equals: Fix.peer)
        }
    }

    func testNftPurchasePreservesSellerBuyerAndExactPrice() throws {
        var source = Fix.action()
        source.NftPurchase = .init(
            auction_type: "fixed_price",
            amount: .init(value: Fix.hugeAmount, token_name: "TON"),
            nft: try Fix.nft(),
            seller: Fix.account(),
            buyer: Fix.account(Fix.peer)
        )
        guard case let .nftPurchase(value) = try AccountEventAction(action: source).type else {
            return XCTFail("Expected NFT purchase")
        }
        XCTAssertEqual(value.auctionType, "fixed_price")
        XCTAssertEqual(value.price.description, Fix.hugeAmount)
        Fix.assertAddress(value.nft.address, equals: Fix.contract)
        Fix.assertAddress(value.seller.address, equals: Fix.owner)
        Fix.assertAddress(value.buyer.address, equals: Fix.peer)
    }
}
