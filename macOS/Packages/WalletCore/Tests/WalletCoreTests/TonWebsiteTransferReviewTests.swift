import Foundation
import WalletCore
import XCTest

final class TonWebsiteTransferReviewTests: XCTestCase {
    private func review(_ fee: UInt64, network: TonNetwork = .testnet, seqno: UInt32 = 12,
                        effects: [String] = ["Transfer 1 T3"]) -> TonWebsiteTransferReview {
        TonWebsiteTransferReview(
            request: Data([1]), network: network, address: "sender", destination: "recipient", nanoTON: "150080871",
            bounce: true, payload: nil, stateInit: nil, payloadHash: nil, stateInitHash: nil, expires: 100,
            seqno: seqno, estimatedFee: fee, effects: effects
        )
    }

    func testOnlyDisplayedTestnetFeeIncreaseIsPermitted() {
        let approved = review(480_967)
        XCTAssertEqual(approved.maximumReviewedFee, 480_977)
        XCTAssertTrue(approved.permits(approved))
        XCTAssertTrue(approved.permits(review(480_968)))
        XCTAssertTrue(approved.permits(review(480_977)))
        XCTAssertFalse(approved.permits(review(480_978)))
        XCTAssertFalse(approved.permits(review(480_966)))
        XCTAssertFalse(approved.permits(review(480_968, seqno: 13)))
        XCTAssertFalse(approved.permits(review(480_968, effects: ["Transfer 2 T3"])))
        XCTAssertFalse(approved.permits(review(480_967, network: .mainnet)))
        XCTAssertEqual(review(.max).maximumReviewedFee, .max)
    }

    func testMainnetStillRequiresExactFee() {
        let approved = review(480_967, network: .mainnet)
        XCTAssertEqual(approved.maximumReviewedFee, 480_967)
        XCTAssertTrue(approved.permits(approved))
        XCTAssertFalse(approved.permits(review(480_968, network: .mainnet)))
    }
}
