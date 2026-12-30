import Foundation
import TonAPI
import XCTest
@testable import fearless

final class TonNftBoundaryRegressionTests: XCTestCase {
    private typealias Fix = TonEventModelFixture

    // Original previews?[2] traps for each non-nil short array; execute after the bounds repair.
    func testMissingImageAcceptsZeroOneAndTwoPreviewsWithoutOutOfBoundsAccess() throws {
        for count in 0 ... 2 {
            var source = try Fix.nft(metadata: [:])
            source.previews = (0 ..< count).map {
                .init(resolution: "custom", url: "https://example.org/preview\($0).png")
            }
            let value = try TonNFT(nftItem: source)
            XCTAssertEqual(value.imageURL?.absoluteString, count == 0 ? nil : "https://example.org/preview0.png")
        }
    }

    func testFallbackImageUsesFiveHundredResolutionRegardlessOfResponseOrder() throws {
        var source = try Fix.nft(metadata: [:])
        source.previews = [
            .init(resolution: "500x500", url: "https://example.org/500.png"),
            .init(resolution: "100x100", url: "https://example.org/100.png"),
            .init(resolution: "5x5", url: "https://example.org/5.png")
        ]
        let value = try TonNFT(nftItem: source)
        XCTAssertEqual(value.imageURL?.absoluteString, "https://example.org/500.png")
        XCTAssertEqual(value.preview.size500, value.imageURL)
    }

    func testSaleOwnerComesFromSaleRecordRatherThanCurrentNftCustodian() throws {
        var source = try Fix.nft()
        source.owner = Fix.account(Fix.contract)
        source.sale = .init(
            address: Fix.token,
            market: Fix.account(Fix.peer),
            owner: Fix.account(),
            price: .init(value: "1", token_name: "TON")
        )
        let value = try TonNFT(nftItem: source)
        Fix.assertAddress(value.owner?.address, equals: Fix.contract)
        Fix.assertAddress(value.sale?.owner?.address, equals: Fix.owner)
        Fix.assertAddress(value.sale?.market.address, equals: Fix.peer)
    }

    func testAbsentSaleOwnerStaysAbsentEvenWithAnNftOwner() throws {
        var source = try Fix.nft()
        source.owner = Fix.account()
        source.sale = .init(
            address: Fix.token,
            market: Fix.account(Fix.peer),
            price: .init(value: "1", token_name: "TON")
        )
        let value = try TonNFT(nftItem: source)
        XCTAssertNil(value.sale?.owner)
        Fix.assertAddress(value.owner?.address, equals: Fix.owner)
    }

    func testInvalidOptionalSaleOwnerDoesNotHideValidNftOrMarket() throws {
        var source = try Fix.nft()
        source.owner = Fix.account()
        source.sale = .init(
            address: Fix.token,
            market: Fix.account(Fix.peer),
            owner: Fix.account("invalid"),
            price: .init(value: "1", token_name: "TON")
        )
        let value = try TonNFT(nftItem: source)
        XCTAssertNil(value.sale?.owner)
        Fix.assertAddress(value.sale?.market.address, equals: Fix.peer)
        Fix.assertAddress(value.owner?.address, equals: Fix.owner)
    }
}
