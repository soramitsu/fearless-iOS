import Kingfisher
import SSFModels
import UIKit
@testable import fearless

final class NftCellImageProbe: ImageViewModelProtocol {
    private weak var target: UIImageView?
    private var active = false
    private(set) var loads: [(size: CGSize, animated: Bool, radius: CGFloat)] = []
    private(set) var cancelledTargets: [ObjectIdentifier] = []

    func loadImage(
        on imageView: UIImageView,
        targetSize: CGSize,
        animated: Bool,
        cornerRadius: CGFloat,
        completionHandler _: ((Result<RetrieveImageResult, KingfisherError>) -> Void)?
    ) {
        target = imageView
        active = true
        loads.append((targetSize, animated, cornerRadius))
    }

    func loadImage(on imageView: UIImageView, targetSize: CGSize, animated: Bool, cornerRadius: CGFloat) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated, cornerRadius: cornerRadius, completionHandler: nil)
    }

    func loadImage(on imageView: UIImageView, targetSize: CGSize, animated: Bool) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated, cornerRadius: 0)
    }

    func loadImage(on imageView: UIImageView, placholder _: Placeholder?, targetSize: CGSize, animated: Bool) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated)
    }

    func cancel(on imageView: UIImageView) {
        cancelledTargets.append(ObjectIdentifier(imageView))
        if target === imageView {
            active = false
        }
    }

    func complete(with image: UIImage) {
        if active {
            target?.image = image
        }
    }
}

final class NftCellActionProbe: NftCellDelegate {
    private(set) var received: [NftCellViewModel] = []
    func handle(cellModel: NftCellViewModel) {
        received.append(cellModel)
    }
}

enum NftCellContractModels {
    static func chain() -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: "nft-cell-test",
            paraId: nil,
            name: "NFT test chain",
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            options: [.ethereum, .nft],
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    static func collection(_ name: String = "Collection A") -> NFTCollection {
        NFTCollection(
            address: "synthetic-collection",
            numberOfTokens: nil,
            isSpam: false,
            title: name,
            name: name,
            creator: nil,
            price: nil,
            media: nil,
            tokenType: .erc721,
            desc: nil,
            opensea: nil,
            chain: chain(),
            totalSupply: nil,
            nfts: nil,
            availableNfts: nil
        )
    }

    static func list(
        image: ImageViewModelProtocol? = nil,
        name: String = "Collection A",
        current: Int? = 2,
        available: Int? = 10,
        locale: Locale = Locale(identifier: "en")
    ) -> NftListCellModel {
        NftListCellModel(
            identity: NftCollectionIdentity(
                ecosystem: "ethereum",
                chainId: chain().chainId,
                collectionId: "synthetic-collection"
            ),
            imageViewModel: image,
            chainNameLabelText: "Displayed chain",
            collection: collection(name),
            currentCount: current,
            availableCount: available,
            locale: locale
        )
    }

    static func token(
        _ id: String = "1",
        type: NftType = .owned,
        name: String? = "Token A",
        description: String? = "Token description",
        locale: Locale = Locale(identifier: "en")
    ) -> NftCellViewModel {
        let nft = NFT(
            chain: chain(),
            tokenId: id,
            title: name,
            description: description,
            smartContract: "synthetic-collection",
            metadata: nil,
            mediaThumbnail: nil,
            media: nil,
            tokenType: .erc721,
            collectionName: nil,
            collection: nil
        )
        return NftCellViewModel(
            imageViewModel: nil,
            name: name,
            description: description,
            type: type,
            nft: nft,
            locale: locale
        )
    }

    static func image(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 3, height: 3)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3, height: 3))
        }
    }
}
