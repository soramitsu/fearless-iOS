import Foundation
import SoraFoundation
import SSFModels

protocol MultiSelectNetworksViewInput: ControllerBackedProtocol {
    func didReceive(viewModel: MultiSelectNetworksViewModel)
}

protocol MultiSelectNetworksInteractorInput: AnyObject {
    func setup(with output: MultiSelectNetworksInteractorOutput)
}

final class MultiSelectNetworksPresenter {
    // MARK: Private properties

    private weak var view: MultiSelectNetworksViewInput?
    private weak var moduleOutput: MultiSelectNetworksModuleOutput?
    private let router: MultiSelectNetworksRouterInput
    private let interactor: MultiSelectNetworksInteractorInput

    private let canSelect: Bool
    private let dataSource: [ChainModel]
    private var selectedChains: Set<ChainModel.Id>
    private let viewModelFactory: MultiSelectNetworksViewModelFactory

    private var viewModel: MultiSelectNetworksViewModel?
    private var searchText: String?

    // MARK: - Constructors

    init(
        canSelect: Bool,
        dataSource: [ChainModel],
        selectedChains: [ChainModel.Id]?,
        viewModelFactory: MultiSelectNetworksViewModelFactory,
        moduleOutput: MultiSelectNetworksModuleOutput?,
        interactor: MultiSelectNetworksInteractorInput,
        router: MultiSelectNetworksRouterInput,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.canSelect = canSelect
        self.dataSource = dataSource
        self.selectedChains = Set(selectedChains ?? [])
        self.viewModelFactory = viewModelFactory
        self.moduleOutput = moduleOutput
        self.interactor = interactor
        self.router = router
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        let viewModel = viewModelFactory.buildViewModel(
            dataSource: dataSource,
            selectedChains: Array(selectedChains),
            searchText: searchText,
            locale: selectedLocale
        )
        self.viewModel = viewModel
        view?.didReceive(viewModel: viewModel)
    }
}

// MARK: - MultiSelectNetworksViewOutput

extension MultiSelectNetworksPresenter: MultiSelectNetworksViewOutput {
    func selectAllDidTapped() {
        guard canSelect, let viewModel = viewModel, !viewModel.cells.isEmpty else { return }
        let visibleIDs = viewModel.cells.map(\.chainId)
        if viewModel.allIsSelected {
            selectedChains.subtract(visibleIDs)
        } else {
            selectedChains.formUnion(visibleIDs)
        }
        provideViewModel()
    }

    func doneButtonDidTapped() {
        guard canSelect else {
            router.dismiss(view: view)
            return
        }
        let selection = dataSource.map(\.chainId).filter { selectedChains.contains($0) }.uniq(predicate: { $0 })
        moduleOutput?.selectedChain(ids: selection)
        router.dismiss(view: view)
    }

    func searchTextDidChanged(_ text: String?) {
        searchText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        provideViewModel()
    }

    func didSelectRow(at indexPath: IndexPath) {
        guard canSelect, let id = viewModel?.cells[safe: indexPath.row]?.chainId else { return }
        if !selectedChains.insert(id).inserted {
            selectedChains.remove(id)
        }
        provideViewModel()
    }

    func didLoad(view: MultiSelectNetworksViewInput) {
        self.view = view
        interactor.setup(with: self)
        provideViewModel()
    }
}

// MARK: - MultiSelectNetworksInteractorOutput

extension MultiSelectNetworksPresenter: MultiSelectNetworksInteractorOutput {}

// MARK: - Localizable

extension MultiSelectNetworksPresenter: Localizable {
    func applyLocalization() {
        guard view != nil else { return }
        provideViewModel()
    }
}

extension MultiSelectNetworksPresenter: MultiSelectNetworksModuleInput {}
