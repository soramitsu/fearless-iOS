import Foundation
import XCTest
@testable import fearless

final class AlchemyNftLegacyMappingTests: AlchemyNftTestCase {
    func testLegacyNftPreservesIdentityMetadataAndCollection() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: AlchemyNftPayloads.hugeToken)]])
        )
        let values = try await result(probe.nfts()); let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(nft.tokenId, AlchemyNftPayloads.hugeToken)
        XCTAssertEqual(nft.smartContract, AlchemyNftFixture.contract)
        XCTAssertEqual(nft.tokenType, .erc721)
        XCTAssertEqual(nft.displayName, "Legacy title")
        XCTAssertEqual(nft.displayDescription, "Legacy description")
        XCTAssertEqual(nft.thumbnailURL?.absoluteString, "https://ipfs.io/ipfs/fixture/poster.png")
        XCTAssertEqual(nft.collection?.displayName, "Gallery")
        XCTAssertEqual(nft.collection?.totalSupply, AlchemyNftPayloads.hugeSupply)
    }

    func testLegacyErc1155IsNotDowngradedToErc721() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(tokenType: "ERC1155")]])
        )
        let values = try await result(probe.nfts())
        XCTAssertEqual(values.first?.tokenType, .erc1155)
        XCTAssertEqual(values.first?.tokenId, "0x2a")
    }

    func testLegacyMalformedOptionalMetadataDoesNotEraseTokenIdentity() async throws {
        let probe = fixture(); var item = AlchemyNftPayloads.legacyNft()
        item["metadata"] = ["name": 123]
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [item]]))
        let values = try await result(probe.nfts()); let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(nft.tokenId, "0x2a")
        XCTAssertNil(nft.metadata?.name)
        XCTAssertEqual(nft.thumbnailURL?.absoluteString, "https://media.invalid/thumbnail.png")
    }

    func testUnknownTokenTypePreservesIndependentlyValidTokenId() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(tokenType: "UNKNOWN")]])
        )
        let values = try await result(probe.nfts())
        XCTAssertEqual(values.first?.tokenId, "0x2a")
        XCTAssertNil(values.first?.tokenType)
    }

    func testLegacyCollectionPreservesExactCountsAndDisplayFields() async throws {
        let probe = fixture(); var collection = AlchemyNftPayloads.collection()
        collection["numDistinctTokensOwned"] = UInt32.max
        try probe.queue.respond(
            .init(endpoint: .collections),
            with: .json(["contracts": [collection], "totalCount": 1])
        )
        let values = try await result(probe.collections()); let item = try XCTUnwrap(values.first)
        XCTAssertEqual(item.numberOfTokens, UInt32.max)
        XCTAssertEqual(item.price, 2.5)
        XCTAssertEqual(item.creator, AlchemyNftFixture.otherOwner)
        XCTAssertEqual(item.displayName, "Gallery")
        XCTAssertEqual(item.displayImageUrl?.absoluteString, "https://ipfs.io/ipfs/gallery/image.png")
        XCTAssertEqual(item.totalSupply, AlchemyNftPayloads.hugeSupply)
    }

    func testLegacyAbsentOwnedArrayIsAnEmptyResult() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": NSNull()]))
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 0)
    }

    func testOwnerFiltersPreserveBothValuesAndWalletAddress() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft()]]))
        let filters = [NftCollectionFilter(type: .spam), NftCollectionFilter(type: .airdrop)]
        let values = try await result(probe.nfts(filters: filters))
        XCTAssertEqual(values.count, 1)
        let request = try XCTUnwrap(probe.queue.requests.first)
        XCTAssertEqual(request.filters, ["SPAM", "AIRDROPS"])
        XCTAssertEqual(request.route.address, AlchemyNftFixture.owner)
        XCTAssertEqual(request.method, "GET")
    }
}
