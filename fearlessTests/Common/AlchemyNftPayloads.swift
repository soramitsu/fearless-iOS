import Foundation
@testable import fearless

enum AlchemyNftPayloads {
    static let hugeToken = "115792089237316195423570985008687907853269984665640564039457584007913129639935"
    static let hugeSupply = "340282366920938463463374607431768211457"

    static func collection(address: String = AlchemyNftFixture.contract) -> [String: Any] {
        ["address": address, "name": "Contract name", "title": "Contract title", "numDistinctTokensOwned": 3,
         "isSpam": false, "tokenType": "ERC721", "contractDeployer": AlchemyNftFixture.otherOwner,
         "totalSupply": hugeSupply, "openSea": [
             "floorPrice": 2.5,
             "collectionName": "Gallery",
             "description": "Collection description",
             "imageUrl": "ipfs://gallery/image.png"
         ],
         "media": [[
             "raw": "ipfs://gallery/original.png",
             "thumbnail": "https://media.invalid/collection.png",
             "format": "png"
         ]]]
    }

    static func legacyNft(id: String = "0x2a", tokenType: String = "ERC721") -> [String: Any] {
        ["id": ["tokenId": id, "tokenMetadata": ["tokenType": tokenType]],
         "title": "Legacy title", "description": "Legacy description",
         "contract": ["address": AlchemyNftFixture.contract],
         "metadata": [
             "name": "Metadata title",
             "description": "Metadata description",
             "poster": "ipfs://fixture/poster.png"
         ],
         "media": [[
             "raw": "ipfs://fixture/original.png",
             "thumbnail": "https://media.invalid/thumbnail.png",
             "format": "png"
         ]],
         "contractMetadata": collection()]
    }

    static func modernNft(
        id: String = "44",
        tokenType: String = "ERC721",
        ownerResponse: Bool = true
    ) -> [String: Any] {
        // Synthetic values; shape follows the linked official v3 response schema.
        ["tokenId": id, "tokenType": tokenType, "name": "Modern 東京 NFT", "description": "Modern description",
         "contract": ["address": AlchemyNftFixture.contract, "name": "Modern contract", "tokenType": tokenType,
                      "totalSupply": hugeSupply, "contractDeployer": AlchemyNftFixture.otherOwner,
                      ownerResponse ? "openSeaMetadata" : "openseaMetadata": [
                          "collectionName": "Modern gallery",
                          "description": "Modern collection",
                          "floorPrice": 2.5
                      ]],
         "image": [
             "cachedUrl": "https://media.invalid/v3-cached.png",
             "thumbnailUrl": "https://media.invalid/v3-thumbnail.png",
             "originalUrl": "ipfs://modern/original.png",
             "contentType": "image/png"
         ],
         "raw": ["metadata": ["name": "Raw title", "description": "Raw description", "image": "ipfs://modern/raw.png"]]]
    }
}
