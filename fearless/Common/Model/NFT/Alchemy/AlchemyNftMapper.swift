import Foundation
import SSFModels

extension AlchemyNftCollection {
    func collection(chain: ChainModel, nftMedia: [NFTMedia]? = nil) -> NFTCollection {
        NFTCollection(
            address: address, numberOfTokens: numDistinctTokensOwned, isSpam: isSpam,
            title: title, name: name, creator: contractDeployer, price: openSea?.floorPrice,
            media: nftMedia ?? media?.map { $0.nftMedia }, tokenType: tokenType,
            desc: openSea?.description, opensea: openSea, chain: chain, totalSupply: totalSupply
        )
    }
}

extension AlchemyNftMediaInfo {
    var nftMedia: NFTMedia {
        NFTMedia(thumbnail: thumbnail, mediaPath: raw ?? gateway, format: format)
    }
}

extension AlchemyNftInfo {
    func nft(chain: ChainModel) -> NFT {
        let nftMedia = image.map { [$0.media] } ?? media?.map { $0.nftMedia }
        let nftMetadata = NFTMetadata(name: metadata?.name, description: metadata?.description, image: metadata?.poster)
        return NFT(
            chain: chain, tokenId: tokenId, title: title, description: description,
            smartContract: contract?.address, metadata: nftMetadata,
            mediaThumbnail: image?.thumbnailUrl ?? image?.cachedUrl ?? metadata?.poster ?? media?.first?.thumbnail,
            media: nftMedia, tokenType: tokenType, collectionName: contractMetadata?.name,
            collection: contractMetadata?.collection(chain: chain, nftMedia: nftMedia)
        )
    }
}
