import UIKit
import Web3
import Web3ContractABI
import RobinHood
import SSFModels
import SSFNetwork
import SoraKeystore

final class MainNftContainerInteractor {
    // MARK: - Private properties

    private weak var output: MainNftContainerInteractorOutput?

    private let nftFetchingService: NFTFetchingServiceProtocol
    private let logger: LoggerProtocol
    private var wallet: MetaAccountModel
    private let eventCenter: EventCenterProtocol
    private var isReady: Bool = false
    private var requestIdentity = UUID()
    private let stateHolder: MainNftContainerStateHolder
    private let userDefaultsStorage: SettingsManagerProtocol

    var showNftsLikeCollection: Bool {
        get {
            let showNftsLikeCollection: Bool = userDefaultsStorage.bool(
                for: NftAppearanceKeys.showNftsLikeCollection.rawValue
            ) ?? true
            return showNftsLikeCollection
        }
        set {
            userDefaultsStorage.set(
                value: newValue,
                for: NftAppearanceKeys.showNftsLikeCollection.rawValue
            )
        }
    }

    init(
        nftFetchingService: NFTFetchingServiceProtocol,
        logger: LoggerProtocol,
        wallet: MetaAccountModel,
        eventCenter: EventCenterProtocol,
        stateHolder: MainNftContainerStateHolder,
        userDefaultsStorage: SettingsManagerProtocol
    ) {
        self.nftFetchingService = nftFetchingService
        self.logger = logger
        self.wallet = wallet
        self.eventCenter = eventCenter
        self.stateHolder = stateHolder
        self.userDefaultsStorage = userDefaultsStorage
        eventCenter.add(observer: self)
    }
}

// MARK: - MainNftContainerInteractorInput

extension MainNftContainerInteractor: MainNftContainerInteractorInput {
    func initialSetup() {
        let wasReady = isReady
        isReady = true

        if !wasReady {
            fetchData()
        }
    }

    func setup(with output: MainNftContainerInteractorOutput) {
        self.output = output
    }

    func fetchData() {
        guard isReady else {
            return
        }

        let identity = UUID()
        requestIdentity = identity
        let selectedWallet = wallet
        let selectedChains = stateHolder.selectedChains
        let filterValues: [NftCollectionFilter] = stateHolder.filters.compactMap {
            $0.items as? [NftCollectionFilter]
        }.reduce([], +).filter { $0.selected }

        Task { @MainActor [weak self, nftFetchingService] in
            do {
                let nfts = try await nftFetchingService.fetchNfts(
                    for: selectedWallet,
                    excludeFilters: filterValues,
                    chains: selectedChains
                )
                guard self?.requestIdentity == identity else { return }

                let ownedCollections = try await nftFetchingService.fetchCollections(
                    for: selectedWallet,
                    excludeFilters: filterValues,
                    chains: selectedChains
                )
                guard self?.requestIdentity == identity else { return }

                let collections = ownedCollections.map { collection in
                    var ownedCollection = collection
                    ownedCollection.nfts = nfts.filter { nft in
                        guard nft.chain.chainId == collection.chain.chainId,
                              let contract = nft.smartContract, !contract.isEmpty,
                              let address = collection.address, !address.isEmpty else { return false }
                        if collection.chain.isEthereumBased {
                            guard let tokenAddress = try? EthereumAddress(hex: contract, eip55: false),
                                  let collectionAddress = try? EthereumAddress(hex: address, eip55: false) else {
                                return false
                            }
                            return tokenAddress.rawAddress == collectionAddress.rawAddress
                        }
                        return contract == address
                    }
                    return ownedCollection
                }.filter { $0.nfts?.isEmpty == false }

                self?.output?.didReceive(collections: collections)
            } catch {
                guard let self = self, self.requestIdentity == identity else { return }
                self.logger.error(error.localizedDescription)
                self.output?.didReceive(collections: [])
            }
        }
    }

    func didSelect(chains: [ChainModel]?) {
        stateHolder.selectedChains = chains
        fetchData()
    }

    func applyFilters(_ filters: [FilterSet]) {
        stateHolder.filters = filters
        fetchData()
    }
}

extension MainNftContainerInteractor: EventVisitorProtocol {
    func processSelectedAccountChanged(event: SelectedAccountChanged) {
        wallet = event.account
        fetchData()
    }
}
