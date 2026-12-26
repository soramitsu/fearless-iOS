import Foundation
import XCTest
@testable import fearless

final class AlchemyNftV3MappingTests: AlchemyNftTestCase {
    func testCurrentOwnerEndpointPreservesV3IdentityAndDisplayName() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [AlchemyNftPayloads.modernNft()]]))
        let values = try await result(probe.nfts())
        let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(nft.tokenId, "44")
        XCTAssertEqual(nft.smartContract, AlchemyNftFixture.contract)
        XCTAssertEqual(nft.displayName, "Modern 東京 NFT")
        let request = try XCTUnwrap(probe.queue.requests.first)
        XCTAssertTrue(request.usesV3)
        XCTAssertEqual(request.endpoint, "getNFTsForOwner")
        XCTAssertEqual(request.route.address, AlchemyNftFixture.owner)
    }

    func testV3OwnedErc1155RetainsLargeTokenAndRawMetadata() async throws {
        let probe = fixture()
        let item = AlchemyNftPayloads.modernNft(id: AlchemyNftPayloads.hugeToken, tokenType: "ERC1155")
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [item]]))
        let values = try await result(probe.nfts()); let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(nft.tokenId, AlchemyNftPayloads.hugeToken)
        XCTAssertEqual(nft.tokenType, .erc1155)
        XCTAssertEqual(nft.metadata?.name, "Raw title")
        XCTAssertEqual(nft.metadata?.description, "Raw description")
        XCTAssertEqual(nft.metadata?.imageURL?.absoluteString, "https://ipfs.io/ipfs/modern/raw.png")
        XCTAssertEqual(nft.displayDescription, "Modern description")
    }

    func testV3OwnerImageAndCapitalizedOpenSeaMetadataArePreserved() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [AlchemyNftPayloads.modernNft()]]))
        let values = try await result(probe.nfts()); let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(nft.thumbnailURL?.absoluteString, "https://media.invalid/v3-thumbnail.png")
        XCTAssertEqual(nft.collection?.address, AlchemyNftFixture.contract)
        XCTAssertEqual(nft.collection?.displayName, "Modern gallery")
        XCTAssertEqual(nft.collection?.price, 2.5)
        XCTAssertEqual(nft.collection?.creator, AlchemyNftFixture.otherOwner)
        XCTAssertEqual(nft.collection?.totalSupply, AlchemyNftPayloads.hugeSupply)
    }

    func testV3MalformedOptionalRawMetadataCannotEraseValidIdentity() async throws {
        let probe = fixture(); var item = AlchemyNftPayloads.modernNft()
        item["raw"] = ["metadata": ["name": 123, "image": NSNull()]]
        item["image"] = NSNull()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [item]]))
        let values = try await result(probe.nfts()); let nft = try XCTUnwrap(values.first)
        XCTAssertEqual(nft.tokenId, "44")
        XCTAssertEqual(nft.smartContract, AlchemyNftFixture.contract)
        XCTAssertEqual(nft.tokenType, .erc721)
        XCTAssertEqual(nft.displayName, "Modern 東京 NFT")
        XCTAssertNil(nft.metadata?.name)
    }

    func testCurrentContractEndpointPreservesLowercaseOpenseaMetadataAndPageKey() async throws {
        let probe = fixture()
        let item = AlchemyNftPayloads.modernNft(ownerResponse: false)
        try probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract),
            with: .json(["nfts": [item], "pageKey": "0x2d"])
        )
        let batch = try await result(probe.page()); let nft = try XCTUnwrap(batch.nfts?.first)
        XCTAssertEqual(nft.tokenId, "44")
        XCTAssertEqual(nft.collection?.displayName, "Modern gallery")
        XCTAssertEqual(nft.thumbnailURL?.absoluteString, "https://media.invalid/v3-thumbnail.png")
        XCTAssertEqual(batch.nextTokenId, "0x2d")
        let request = try XCTUnwrap(probe.queue.requests.first)
        XCTAssertTrue(request.usesV3)
        XCTAssertEqual(request.endpoint, "getNFTsForContract")
        XCTAssertEqual(request.metadata, "true")
        XCTAssertEqual(request.limit, "100")
    }

    func testCurrentOwnerLookupPreservesMultipleOwnersAndExactLargeToken() async throws {
        let probe = fixture()
        let token = AlchemyNftPayloads.hugeToken
        let expected = [AlchemyNftFixture.owner, AlchemyNftFixture.otherOwner]
        try probe.queue.respond(
            .init(endpoint: .owners, address: AlchemyNftFixture.contract, token: token),
            with: .json(["owners": expected, "pageKey": NSNull()])
        )
        let owners = try await result(probe.owners(token: token))
        XCTAssertEqual(owners, expected)
        let request = try XCTUnwrap(probe.queue.requests.first)
        XCTAssertTrue(request.usesV3)
        XCTAssertEqual(request.endpoint, "getOwnersForNFT")
        XCTAssertEqual(request.route.token, token)
        XCTAssertEqual(request.route.address, AlchemyNftFixture.contract)
    }

    func testCurrentCollectionEndpointPreservesOwnershipCountsAndSpamStatus() async throws {
        let probe = fixture()
        let item: [String: Any] = ["address": AlchemyNftFixture.contract, "totalBalance": 912,
                                   "numDistinctTokensOwned": 80, "isSpam": true, "tokenId": "0x01"]
        try probe.queue.respond(.init(endpoint: .collections), with: .json(["contracts": [item], "totalCount": 1]))
        let values = try await result(probe.collections()); let collection = try XCTUnwrap(values.first)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(collection.address, AlchemyNftFixture.contract)
        XCTAssertEqual(collection.numberOfTokens, 80)
        XCTAssertEqual(collection.isSpam, true)
        XCTAssertEqual(collection.chain.chainId, "1")
        let request = try XCTUnwrap(probe.queue.requests.first)
        XCTAssertTrue(request.usesV3)
        XCTAssertEqual(request.endpoint, "getContractsForOwner")
    }
}
