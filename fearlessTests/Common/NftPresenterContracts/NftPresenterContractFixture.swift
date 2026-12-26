import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

enum NftPresenterContractModels {
    static func token(title: String = "Original title", id: String = "0x2a", collection: NFTCollection? = nil) -> NFT {
        NFT(
            chain: MainNftContractModels.chain(),
            tokenId: id,
            title: title,
            description: "Token description",
            smartContract: MainNftContractModels.contract,
            metadata: nil,
            mediaThumbnail: nil,
            media: nil,
            tokenType: .erc721,
            collectionName: nil,
            collection: collection
        )
    }

    static func collection(name: String = "Collection title", owned: [NFT] = [], available: [NFT] = []) -> NFTCollection {
        NFTCollection(
            address: MainNftContractModels.contract,
            numberOfTokens: nil,
            isSpam: false,
            title: name,
            name: name,
            creator: "Collection creator",
            price: nil,
            media: nil,
            tokenType: .erc721,
            desc: "Collection description",
            opensea: nil,
            chain: MainNftContractModels.chain(),
            totalSupply: "100",
            nfts: owned,
            availableNfts: available
        )
    }
}

final class NftPresenterRouteProbe: NftDetailsRouterInput, NftCollectionRouterInput {
    struct Send {
        let nft: NFT
        let wallet: fearless.MetaAccountModel
        let view: ControllerBackedProtocol?
    }

    struct Details {
        let nft: NFT
        let type: NftType
        let wallet: fearless.MetaAccountModel
        let address: String
        let view: ControllerBackedProtocol?
    }

    var sends: [Send] = []
    var details: [Details] = []
    var dismissals: [ControllerBackedProtocol?] = []
    var shares: [[Any]] = []
    var shareViews: [ControllerBackedProtocol?] = []
    var statuses: [Bool] = []

    func openSend(nft: NFT, wallet: fearless.MetaAccountModel, from view: ControllerBackedProtocol?) {
        sends.append(Send(nft: nft, wallet: wallet, view: view))
    }

    func openNftDetails(
        nft: NFT,
        type: NftType,
        wallet: fearless.MetaAccountModel,
        address: String,
        from view: ControllerBackedProtocol?
    ) {
        details.append(Details(nft: nft, type: type, wallet: wallet, address: address, view: view))
    }

    func dismiss(view: ControllerBackedProtocol?) {
        dismissals.append(view)
    }

    func share(source: UIActivityItemSource, from view: ControllerBackedProtocol?, with _: SharingCompletionHandler?) {
        shares.append([source])
        shareViews.append(view)
    }

    func share(sources: [Any], from view: ControllerBackedProtocol?, with _: SharingCompletionHandler?) {
        shares.append(sources)
        shareViews.append(view)
    }

    func presentStatus(with _: ApplicationStatusAlertEvent, animated: Bool) {
        statuses.append(animated)
    }

    func dismissStatus(with _: ApplicationStatusAlertEvent?, animated _: Bool) {}
}

final class NftDetailsInputProbe: NftDetailsInteractorInput {
    weak var output: NftDetailsInteractorOutput?
    var setups = 0
    func setup(with output: NftDetailsInteractorOutput) {
        self.output = output; setups += 1
    }
}

final class NftCollectionInputProbe: NftCollectionInteractorInput {
    weak var output: NftCollectionInteractorOutput?
    var setups = 0
    var appearances = 0
    var fetches = 0
    func setup(with output: NftCollectionInteractorOutput) {
        self.output = output; setups += 1
    }

    func initialSetup() {
        appearances += 1
    }

    func fetchData() {
        fetches += 1
    }
}

final class NftDetailsViewProbe: UIViewController, NftDetailsViewInput {
    var models: [NftDetailViewModel] = []
    func didReceive(viewModel: NftDetailViewModel) {
        models.append(viewModel)
    }
}

final class NftCollectionViewProbe: UIViewController, NftCollectionViewInput {
    var models: [NftCollectionViewModel] = []
    func didReceive(viewModel: NftCollectionViewModel) {
        models.append(viewModel)
    }
}

final class NftCollectionFactoryProbe: NftCollectionViewModelFactoryProtocol {
    let real = NftCollectionViewModelFactory()
    var locales: [Locale] = []
    var collections: [NFTCollection] = []
    func buildViewModel(from collection: NFTCollection, locale: Locale) -> NftCollectionViewModel {
        collections.append(collection)
        locales.append(locale)
        return real.buildViewModel(from: collection, locale: locale)
    }
}

@MainActor
final class NftDetailsPresenterFixture {
    let input = NftDetailsInputProbe()
    let router = NftPresenterRouteProbe()
    let wallet = MainNftContractModels.wallet()
    let original: NFT
    var view: NftDetailsViewProbe? = NftDetailsViewProbe()
    let presenter: NftDetailsPresenter

    init(type: NftType = .owned, nft: NFT? = nil) throws {
        original = nft ?? NftPresenterContractModels.token()
        presenter = try NftDetailsPresenter(
            interactor: input,
            router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            address: "owner-address",
            viewModelFactory: NftDetailViewModelFactory(),
            nft: original,
            wallet: wallet,
            type: type
        )
        try presenter.didLoad(view: XCTUnwrap(view))
    }
}

@MainActor
final class NftCollectionPresenterFixture {
    let input = NftCollectionInputProbe()
    let router = NftPresenterRouteProbe()
    let factory = NftCollectionFactoryProbe()
    let wallet = MainNftContractModels.wallet()
    var view: NftCollectionViewProbe? = NftCollectionViewProbe()
    let presenter: NftCollectionPresenter

    init() throws {
        presenter = try NftCollectionPresenter(
            interactor: input,
            router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            viewModelFactory: factory,
            address: "owner-address",
            wallet: wallet
        )
        try presenter.didLoad(view: XCTUnwrap(view))
    }
}
