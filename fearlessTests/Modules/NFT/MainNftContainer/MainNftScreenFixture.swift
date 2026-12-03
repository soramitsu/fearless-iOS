import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class MainNftScreenFixture {
    let output = MainNftScreenOutput()
    let screen: MainNftContainerViewController
    private var window: UIWindow?

    init(load: Bool = true) throws {
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        screen = MainNftContainerViewController(output: output, localizationManager: locale)
        if load {
            screen.loadViewIfNeeded()
        }
    }

    deinit {
        window?.isHidden = true
        window?.rootViewController = nil
    }

    var layout: MainNftContainerViewLayout {
        screen.rootView
    }

    var table: UITableView {
        layout.tableView
    }

    var grid: UICollectionView {
        layout.collectionView
    }

    func model(_ name: String, network: String = "one", image: ImageViewModelProtocol? = nil) -> NftListCellModel {
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "screen-\(network)",
            paraId: nil,
            name: "Network \(network)",
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            options: [.ethereum, .nft],
            iosMinAppVersion: nil,
            identityChain: nil
        )
        let collectionId = "collection-\(name)"
        let collection = NFTCollection(
            address: collectionId,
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
            chain: chain,
            totalSupply: nil,
            nfts: nil,
            availableNfts: nil
        )
        return NftListCellModel(
            identity: NftCollectionIdentity(
                ecosystem: "ethereum",
                chainId: chain.chainId,
                collectionId: collectionId
            ),
            imageViewModel: image,
            chainNameLabelText: chain.name,
            collection: collection,
            currentCount: 2,
            availableCount: 5,
            locale: Locale(identifier: "en")
        )
    }

    func models() -> [NftNetworkSectionModel] {
        [NftNetworkSectionModel(chainId: "screen-one", networkTitle: "Network one", items: [model("Alpha"), model("Beta")]),
         NftNetworkSectionModel(chainId: "screen-two", networkTitle: "Network two", items: [model("Gamma", network: "two")])]
    }

    func bind(_ models: [NftNetworkSectionModel]?) {
        screen.didReceive(viewModels: models)
        screen.view.layoutIfNeeded()
    }

    func show(_ appearance: NftCollectionAppearance) {
        screen.didReceive(appearance: appearance)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        table.layoutIfNeeded()
        grid.layoutIfNeeded()
        self.window = window
    }

    func tableRefresh() throws -> UIRefreshControl {
        try XCTUnwrap(table.refreshControl)
    }

    func gridRefresh() throws -> UIRefreshControl {
        try XCTUnwrap(grid.refreshControl)
    }
}

final class MainNftScreenOutput: MainNftContainerViewOutput {
    weak var view: MainNftContainerViewInput?
    var loads = 0
    var appearances = 0
    var refreshes = 0
    var filters = 0
    var collections = 0
    var tables = 0
    var selected: [NFTCollection] = []
    func didLoad(view: MainNftContainerViewInput) {
        self.view = view; loads += 1
    }

    func didSelect(collection: NFTCollection) {
        selected.append(collection)
    }

    func didPullToRefresh() {
        refreshes += 1
    }

    func viewAppeared() {
        appearances += 1
    }

    func didTapFilterButton() {
        filters += 1
    }

    func didTapCollectionButton() {
        collections += 1
    }

    func didTapTableButton() {
        tables += 1
    }
}
