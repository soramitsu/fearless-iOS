import Foundation
import TonAPI
import XCTest
@testable import fearless

// These cases require the separately retained guarded parser repair before execution:
// the original BigUInt(stringLiteral:) initializer traps on invalid remote strings.
final class TonEventMalformedAmountTests: XCTestCase {
    private typealias Fix = TonEventModelFixture
    private let invalidAmounts = ["", "-1", "+1", "1.5", "1e3", " 1", "1 ", "0x10", "abc", "１２"]

    func testMalformedTransferAmountsThrowAndValidLargeAmountStillConverts() throws {
        for amount in invalidAmounts {
            XCTAssertThrowsError(
                try AccountEventAction.JettonTransfer(jettonTransfer: Fix.transfer(amount: amount)),
                amount
            )
        }
        XCTAssertEqual(
            try AccountEventAction.JettonTransfer(jettonTransfer: Fix.transfer()).amount.description,
            Fix.hugeAmount
        )
    }

    func testMalformedMintAmountsThrowAndZeroStillConverts() throws {
        for amount in invalidAmounts {
            XCTAssertThrowsError(try AccountEventAction.JettonMint(jettonMint: .init(
                recipient: Fix.account(), recipients_wallet: Fix.peer, amount: amount, jetton: Fix.jetton()
            )), amount)
        }
        XCTAssertEqual(try AccountEventAction.JettonMint(jettonMint: .init(
            recipient: Fix.account(), recipients_wallet: Fix.peer, amount: "0", jetton: Fix.jetton()
        )).amount, 0)
    }

    func testMalformedBurnAmountsThrowAndValidLargeAmountStillConverts() throws {
        for amount in invalidAmounts {
            XCTAssertThrowsError(try AccountEventAction.JettonBurn(jettonBurn: .init(
                sender: Fix.account(), senders_wallet: Fix.peer, amount: amount, jetton: Fix.jetton()
            )), amount)
        }
        XCTAssertEqual(try AccountEventAction.JettonBurn(jettonBurn: .init(
            sender: Fix.account(), senders_wallet: Fix.peer, amount: Fix.hugeAmount, jetton: Fix.jetton()
        )).amount.description, Fix.hugeAmount)
    }

    func testMalformedSwapInputAndOutputThrowIndependently() throws {
        for amount in invalidAmounts {
            for pair in [(amount, "1"), ("1", amount)] {
                XCTAssertThrowsError(try AccountEventAction.JettonSwap(jettonSwap: .init(
                    dex: "stonfi", amount_in: pair.0, amount_out: pair.1,
                    user_wallet: Fix.account(), router: Fix.account(Fix.peer)
                )), amount)
            }
        }
        let valid = try AccountEventAction.JettonSwap(jettonSwap: .init(
            dex: "stonfi", amount_in: "0001", amount_out: Fix.hugeAmount,
            user_wallet: Fix.account(), router: Fix.account(Fix.peer)
        ))
        XCTAssertEqual(valid.amountIn, 1)
        XCTAssertEqual(valid.amountOut.description, Fix.hugeAmount)
    }

    func testMalformedAuctionPriceThrowsWithoutLosingValidBidSupport() throws {
        for amount in invalidAmounts {
            XCTAssertThrowsError(try AccountEventAction.AuctionBid(auctionBid: .init(
                auction_type: "auction", amount: .init(value: amount, token_name: "TON"),
                bidder: Fix.account(), auction: Fix.account(Fix.peer)
            )), amount)
        }
        let valid = try AccountEventAction.AuctionBid(auctionBid: .init(
            auction_type: "auction", amount: .init(value: "0", token_name: "TON"),
            bidder: Fix.account(), auction: Fix.account(Fix.peer)
        ))
        XCTAssertEqual(valid.price.amount, 0)
        XCTAssertEqual(valid.price.tokenName, "TON")
    }

    func testMalformedPurchasePriceThrowsWithoutLosingValidPurchaseSupport() throws {
        let nft = try Fix.nft()
        for amount in invalidAmounts {
            XCTAssertThrowsError(try AccountEventAction.NFTPurchase(nftPurchase: .init(
                auction_type: "fixed_price", amount: .init(value: amount, token_name: "TON"),
                nft: nft, seller: Fix.account(), buyer: Fix.account(Fix.peer)
            )), amount)
        }
        XCTAssertEqual(try AccountEventAction.NFTPurchase(nftPurchase: .init(
            auction_type: "fixed_price", amount: .init(value: Fix.hugeAmount, token_name: "TON"),
            nft: nft, seller: Fix.account(), buyer: Fix.account(Fix.peer)
        )).price.description, Fix.hugeAmount)
    }

    func testActionBoundaryPropagatesMalformedRemoteAmounts() throws {
        var action = Fix.action()
        action.JettonTransfer = Fix.transfer(amount: "invalid")
        XCTAssertThrowsError(try AccountEventAction(action: action))
        action.JettonTransfer = Fix.transfer(amount: "2")
        guard case let .jettonTransfer(value) = try AccountEventAction(action: action).type else {
            return XCTFail("Valid subsequent event must still convert")
        }
        XCTAssertEqual(value.amount, 2)
    }
}
