import Foundation
import SSFModels
import XCTest
@testable import fearless

final class NftDetailsTests: XCTestCase {
    func testNameUsesTitleThenMetadataThenCollectionAndToken() {
        XCTAssertEqual(nft(title: "Title", metadata: metadata(name: "Metadata")).displayName, "Title")
        XCTAssertEqual(nft(title: "", metadata: metadata(name: "Metadata")).displayName, "Metadata")
        XCTAssertEqual(
            nft(metadata: metadata(name: ""), collection: collection(name: "Series")).displayName,
            "Series #42"
        )
        XCTAssertEqual(nft().displayName, "#42")
        XCTAssertNil(nft(tokenId: nil).displayName)
    }

    func testDescriptionUsesFirstNonemptyDescription() {
        let collection = collection(openSea: openSea(description: "Collection description"))
        let metadata = metadata(description: "Metadata description")
        XCTAssertEqual(
            nft(description: "Description", metadata: metadata, collection: collection).displayDescription,
            "Description"
        )
        XCTAssertEqual(
            nft(description: "", metadata: metadata, collection: collection).displayDescription,
            "Metadata description"
        )
        XCTAssertEqual(
            nft(metadata: self.metadata(description: ""), collection: collection).displayDescription,
            "Collection description"
        )
        XCTAssertNil(nft().displayDescription)
    }

    func testThumbnailUsesExplicitThumbnailThenMetadataThenFirstImage() {
        let video = NFTMedia(thumbnail: nil, mediaPath: "https://example.org/movie.mp4", format: "mp4")
        let image = NFTMedia(thumbnail: nil, mediaPath: "https://example.org/art.png", format: "png")
        let metadata = metadata(image: "https://example.org/metadata.png")
        XCTAssertEqual(
            nft(metadata: metadata, thumbnail: "https://example.org/thumb.png", media: [image]).thumbnailURL?
                .lastPathComponent,
            "thumb.png"
        )
        XCTAssertEqual(nft(metadata: metadata, media: [image]).thumbnailURL?.lastPathComponent, "metadata.png")
        XCTAssertEqual(nft(media: [video, image]).thumbnailURL?.lastPathComponent, "art.png")
        XCTAssertNil(nft(media: [video]).thumbnailURL)
    }

    func testIPFSThumbnailsAreFetchableHTTPSURLsForTokensAndCollections() {
        XCTAssertEqual(
            nft(thumbnail: "ipfs://bafy/art.png").thumbnailURL?.absoluteString,
            "https://ipfs.io/ipfs/bafy/art.png"
        )
        let collection = collection(openSea: openSea(image: "ipfs://bafy/art.png"))
        XCTAssertEqual(collection.displayImageUrl?.absoluteString, "https://ipfs.io/ipfs/bafy/art.png")
        XCTAssertEqual(collection.displayThumbnailImageUrl?.absoluteString, "https://ipfs.io/ipfs/bafy/art.png")
    }

    func testIPFSNormalizationPreservesCIDPathsAndNonIPFSSchemes() throws {
        let cases = [
            "ipfs://bafy/ipfs-picture.png": "https://ipfs.io/ipfs/bafy/ipfs-picture.png",
            "ipfs://ipfs/bafy/art.png": "https://ipfs.io/ipfs/bafy/art.png",
            "https://example.org/ipfs/art.png": "https://example.org/ipfs/art.png",
            "http://example.org/ipfs/art.png": "http://example.org/ipfs/art.png"
        ]
        for (input, expected) in cases {
            XCTAssertEqual(try XCTUnwrap(URL(string: input)).normalizedIpfsURL?.absoluteString, expected)
        }
    }

    func testCollectionNameUsesOpenSeaThenCollectionThenFirstToken() {
        XCTAssertEqual(collection(name: "Series", openSea: openSea(name: "OpenSea")).displayName, "OpenSea")
        XCTAssertEqual(collection(name: "Series", openSea: openSea(name: "")).displayName, "Series")
        var value = collection(name: "")
        value.nfts = [nft(title: "First")]
        XCTAssertEqual(value.displayName, "First")
        XCTAssertNil(collection().displayName)
    }

    func testCollectionArtworkUsesFirstImageThenFirstToken() {
        let video = NFTMedia(
            thumbnail: "https://example.org/video.png",
            mediaPath: "https://example.org/video.mp4",
            format: "mp4"
        )
        let image = NFTMedia(thumbnail: "ipfs://bafy/thumb.png", mediaPath: "ipfs://bafy/art.png", format: "png")
        var value = collection(media: [video, image])
        XCTAssertEqual(value.displayImageUrl?.absoluteString, "https://ipfs.io/ipfs/bafy/art.png")
        XCTAssertEqual(value.displayThumbnailImageUrl?.absoluteString, "https://ipfs.io/ipfs/bafy/thumb.png")
        value = collection(media: [video])
        value.nfts = [nft(thumbnail: "https://example.org/token.png")]
        XCTAssertEqual(value.displayImageUrl?.lastPathComponent, "token.png")
        XCTAssertEqual(value.displayThumbnailImageUrl?.lastPathComponent, "token.png")
        XCTAssertNil(collection().displayImageUrl)
        XCTAssertNil(collection().displayThumbnailImageUrl)
    }

    func testMediaClassificationsAndMissingURLsRemainExplicit() {
        let image = NFTMedia(thumbnail: nil, mediaPath: nil, format: "png")
        XCTAssertTrue(image.isImage)
        XCTAssertFalse(image.isVideo)
        XCTAssertNil(image.normalizedURL)
        XCTAssertNil(image.normalizedThumbnailURL)
        let video = NFTMedia(thumbnail: nil, mediaPath: nil, format: "mp4")
        XCTAssertTrue(video.isVideo)
        XCTAssertFalse(video.isImage)
        let unknown = NFTMedia(thumbnail: nil, mediaPath: nil, format: nil)
        XCTAssertFalse(unknown.isImage)
        XCTAssertFalse(unknown.isVideo)
        XCTAssertNil(metadata().imageURL)
        XCTAssertEqual(
            metadata(image: "ipfs://bafy/art.png").imageURL?.absoluteString,
            "https://ipfs.io/ipfs/bafy/art.png"
        )
    }

    private func nft(
        tokenId: String? = "42", title: String? = nil, description: String? = nil,
        metadata: NFTMetadata? = nil, thumbnail: String? = nil, media: [NFTMedia]? = nil,
        collection: NFTCollection? = nil
    ) -> NFT {
        NFT(
            chain: chain,
            tokenId: tokenId,
            title: title,
            description: description,
            smartContract: "contract",
            metadata: metadata,
            mediaThumbnail: thumbnail,
            media: media,
            tokenType: .erc721,
            collectionName: nil,
            collection: collection
        )
    }

    private func metadata(name: String? = nil, description: String? = nil, image: String? = nil) -> NFTMetadata {
        NFTMetadata(name: name, description: description, image: image)
    }

    private func collection(
        name: String? = nil, media: [NFTMedia]? = nil, openSea: AlchemyNftOpenseaInfo? = nil
    ) -> NFTCollection {
        NFTCollection(
            address: "contract",
            numberOfTokens: nil,
            isSpam: nil,
            title: nil,
            name: name,
            creator: nil,
            price: nil,
            media: media,
            tokenType: .erc721,
            desc: nil,
            opensea: openSea,
            chain: chain
        )
    }

    private func openSea(
        name: String? = nil,
        description: String? = nil,
        image: String? = nil
    ) -> AlchemyNftOpenseaInfo {
        AlchemyNftOpenseaInfo(
            floorPrice: nil,
            collectionName: name,
            collectionSlug: nil,
            safelistRequestStatus: nil,
            imageUrl: image,
            description: description,
            externalUrl: nil,
            twitterUsername: nil,
            bannerImageUrl: nil,
            lastIngestedAt: nil
        )
    }

    private var chain: ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: "1",
            parentId: nil,
            paraId: nil,
            name: "Ethereum",
            assets: [],
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            icon: nil,
            options: nil,
            externalApi: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }
}
