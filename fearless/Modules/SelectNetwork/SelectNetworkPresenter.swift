import Foundation
import SoraFoundation
import SSFModels

final class SelectNetworkPresenter {
    // MARK: Private properties

    private weak var view: SelectNetworkViewInput?
    private let router: SelectNetworkRouterInput
    private let interactor: SelectNetworkInteractorInput

    private let selectedChainId: ChainModel.Id?
    private let viewModelFactory: SelectNetworkViewModelFactoryProtocol
    private let selectedMetaAccount: MetaAccountModel
    private let includingAllNetworks: Bool
    private let searchTextsViewModel: TextSearchViewModel?
    private let contextTag: Int?

    private var viewModels: [SelectableIconDetailsListViewModel] = []
    private var fullViewModels: [SelectableIconDetailsListViewModel] = []
    private var networkItems: [SelectNetworkItem] = []
    private var query = ""
    private var didComplete = false

    // MARK: - Constructors

    init(
        viewModelFactory: SelectNetworkViewModelFactoryProtocol,
        selectedMetaAccount: MetaAccountModel,
        selectedChainId: ChainModel.Id?,
        includingAllNetworks: Bool,
        searchTextsViewModel: TextSearchViewModel?,
        contextTag: Int?,
        interactor: SelectNetworkInteractorInput,
        router: SelectNetworkRouterInput,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.viewModelFactory = viewModelFactory
        self.selectedMetaAccount = selectedMetaAccount
        self.selectedChainId = selectedChainId
        self.includingAllNetworks = includingAllNetworks
        self.searchTextsViewModel = searchTextsViewModel
        self.contextTag = contextTag
        self.interactor = interactor
        self.router = router
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        guard !didComplete else { return }
        fullViewModels = viewModelFactory.buildViewModel(
            items: networkItems,
            selectedMetaAccount: selectedMetaAccount,
            selectedChainId: selectedChainId,
            locale: selectedLocale
        )
        applySearch()
    }

    private func applySearch() {
        viewModels = query.isEmpty ? fullViewModels : fullViewModels.filter { $0.title.lowercased().contains(query) }
        view?.didReload()
    }

    private func complete(with chain: ChainModel?) {
        guard let view = view, !didComplete else { return }
        didComplete = true
        router.complete(on: view, selecting: chain, contextTag: contextTag)
    }
}

// MARK: - SelectNetworkViewOutput

extension SelectNetworkPresenter: SelectNetworkViewOutput {
    var numberOfItems: Int {
        viewModels.count
    }

    func item(at index: Int) -> SelectableViewModelProtocol {
        viewModels[index]
    }

    func selectItem(at index: Int) {
        guard !didComplete, let row = viewModels[safe: index] else { return }
        guard let id = row.identifier else {
            if includingAllNetworks {
                complete(with: nil)
            }
            return
        }
        guard let chain = networkItems.first(where: { $0.chain?.chainId == id })?.chain else { return }
        complete(with: chain)
    }

    func searchItem(with text: String?) {
        guard !didComplete else { return }
        query = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        applySearch()
    }

    func didLoad(view: SelectNetworkViewInput) {
        self.view = view
        interactor.setup(with: self)
        view.bind(viewModel: searchTextsViewModel)
    }

    func willDisappear() {
        complete(with: nil)
    }
}

// MARK: - SelectNetworkInteractorOutput

extension SelectNetworkPresenter: SelectNetworkInteractorOutput {
    func didReceiveChains(result: Result<[ChainModel], Error>) {
        guard !didComplete else { return }
        switch result {
        case let .success(chains):
            var items: [SelectNetworkItem] = []
            if includingAllNetworks {
                items.append(.allNetworks)
            }
            chains.forEach { items.append(.chain($0)) }
            networkItems = items
            provideViewModel()
        case let .failure(error):
            router.present(error: error, from: view, locale: selectedLocale)
        }
    }
}

// MARK: - Localizable

extension SelectNetworkPresenter: Localizable {
    func applyLocalization() {
        provideViewModel()
    }
}

extension SelectNetworkPresenter: SelectNetworkModuleInput {}
