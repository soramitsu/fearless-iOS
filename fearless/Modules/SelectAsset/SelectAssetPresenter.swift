import Foundation
import SoraFoundation
import SSFModels

final class SelectAssetPresenter {
    private weak var view: SelectAssetViewInput?
    private let router: SelectAssetRouterInput
    private let interactor: SelectAssetInteractorInput
    private let selectedAssetId: String?
    private let viewModelFactory: SelectAssetViewModelFactoryProtocol
    private let wallet: MetaAccountModel
    private let searchTextsViewModel: TextSearchViewModel?
    private let output: SelectAssetModuleOutput
    private let contextTag: Int?
    private let factoryOperationQueue = OperationQueue()
    private var accountInfos: [ChainAssetKey: AccountInfo?] = [:]
    private var viewModels: [SelectAssetCellViewModel] = []
    private var fullViewModels: [SelectAssetCellViewModel] = []
    private var chainAssets: [ChainAsset] = []
    private var selectedChainAsset: ChainAsset?
    private var query: String?
    private var requestId = UUID()
    private var isCompleting = false
    private var resultDelivered = false

    init(
        viewModelFactory: SelectAssetViewModelFactoryProtocol,
        wallet: MetaAccountModel,
        selectedAssetId: AssetModel.Id?,
        searchTextsViewModel: TextSearchViewModel?,
        interactor: SelectAssetInteractorInput,
        router: SelectAssetRouterInput,
        output: SelectAssetModuleOutput,
        localizationManager: LocalizationManagerProtocol,
        contextTag: Int?
    ) {
        self.viewModelFactory = viewModelFactory
        self.wallet = wallet
        self.selectedAssetId = selectedAssetId
        self.searchTextsViewModel = searchTextsViewModel
        self.interactor = interactor
        self.router = router
        self.output = output
        self.contextTag = contextTag
        self.localizationManager = localizationManager
    }

    private func provideViewModel() {
        guard !isCompleting, !resultDelivered else { return }
        factoryOperationQueue.cancelAllOperations()
        let requestId = UUID()
        self.requestId = requestId
        let wallet = wallet
        let assets = chainAssets
        let infos = accountInfos
        let locale = selectedLocale
        let selectedAssetId = selectedAssetId
        let factory = viewModelFactory
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, unowned operation] in
            guard !operation.isCancelled else { return }
            let models = factory.buildViewModel(
                wallet: wallet,
                chainAssets: assets,
                accountInfos: infos,
                locale: locale,
                selectedAssetId: selectedAssetId
            )
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestId == requestId, !isCompleting, !resultDelivered else { return }
                fullViewModels = models
                applySearch()
            }
        }
        factoryOperationQueue.addOperation(operation)
    }

    private func applySearch() {
        if let query, !query.isEmpty {
            viewModels = fullViewModels.filter {
                $0.symbol.lowercased().contains(query) || $0.name.lowercased().contains(query)
            }
        } else {
            viewModels = fullViewModels
        }
        view?.didReload()
    }

    private func onMain(_ action: @escaping (SelectAssetPresenter) -> Void) {
        if Thread.isMainThread { action(self) } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                action(self)
            }
        }
    }
}

extension SelectAssetPresenter: SelectAssetViewOutput {
    var numberOfItems: Int { viewModels.count }
    func item(at index: Int) -> SelectableViewModelProtocol { viewModels[index] }

    func selectItem(at index: Int) {
        guard let view = view else { return }
        guard
            let selectedViewModel = viewModels[safe: index],
            let selectedChainAsset = chainAssets.first(where: { chainAsset in
                chainAsset.assetKey == selectedViewModel.assetKey
            })
        else {
            output.assetSelection(didCompleteWith: nil, contextTag: contextTag)
            router.dismiss(view: view)
            return
        }
        router.dismiss(view: view)
    }

    func searchItem(with text: String?) {
        query = text?.lowercased()
        applySearch()
    }

    func didLoad(view: SelectAssetViewInput) {
        self.view = view
        interactor.setup(with: self)
        view.bind(viewModel: searchTextsViewModel)
    }

    func willDisappear() {
        guard !resultDelivered else { return }
        resultDelivered = true
        factoryOperationQueue.cancelAllOperations()
        output.assetSelection(didCompleteWith: selectedChainAsset, contextTag: contextTag)
    }
}

extension SelectAssetPresenter: SelectAssetInteractorOutput {
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        onMain { presenter in
            guard !presenter.isCompleting, !presenter.resultDelivered else { return }
            switch result {
            case let .success(info):
                guard let accountId = presenter.wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId
                else { return }
                presenter.accountInfos[chainAsset.uniqueKey(accountId: accountId)] = info
                presenter.provideViewModel()
            case let .failure(error):
                presenter.router.present(error: error, from: presenter.view, locale: presenter.selectedLocale)
            }
        }
    }

    func didReceiveChainAssets(result: Result<[ChainAsset], Error>) {
        switch result {
        case let .success(chainAssets):
            var items: [ChainAsset] = []
            chainAssets.forEach { items.append($0) }
            self.chainAssets = items
            provideViewModel()
        case let .failure(error):
            // Chain assets arrive on the fetching queue; the error sheet is UIKit and must be built on main.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.router.present(error: error, from: self.view, locale: self.selectedLocale)
            }
        }
    }
}

extension SelectAssetPresenter: Localizable {
    func applyLocalization() { provideViewModel() }
}

extension SelectAssetPresenter: SelectAssetModuleInput {
    func update(with chainAssets: [ChainAsset]) { interactor.update(with: chainAssets) }
}
