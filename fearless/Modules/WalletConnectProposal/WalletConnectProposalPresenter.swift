import Foundation
import FearlessWalletConnect
import SoraFoundation
import SSFModels

protocol WalletConnectProposalViewInput: ControllerBackedProtocol, LoadableViewProtocol {
    func didReceive(viewModel: WalletConnectProposalViewModel)
}

protocol WalletConnectProposalInteractorInput: AnyObject {
    func setup(with output: WalletConnectProposalInteractorOutput)
    func submit(proposalDecision: WalletConnectProposalDecision) async throws
    func submitDisconnect(topic: String) async throws
}

final class WalletConnectProposalPresenter {
    // MARK: Private properties

    private weak var view: WalletConnectProposalViewInput?
    private let router: WalletConnectProposalRouterInput
    private let interactor: WalletConnectProposalInteractorInput

    private let status: SessionStatus
    private let walletConnectModelFactory: WalletConnectModelFactory
    private let viewModelFactory: WalletConnectProposalViewModelFactory
    private let dataValidatingFactory: WalletConnectProposalDataValidating
    private let logger: LoggerProtocol

    private var viewModel: WalletConnectProposalViewModel?
    private var wallets: [MetaAccountModel] = []
    private var chains: [ChainModel] = []
    private var optionalChainsIds: [ChainModel.Id]?
    private var hasSelectedOptionalChains = false
    private let actionState = WalletConnectProposalActionState()

    // MARK: - Constructors

    init(
        status: SessionStatus,
        walletConnectModelFactory: WalletConnectModelFactory,
        viewModelFactory: WalletConnectProposalViewModelFactory,
        dataValidatingFactory: WalletConnectProposalDataValidating,
        logger: LoggerProtocol,
        interactor: WalletConnectProposalInteractorInput,
        router: WalletConnectProposalRouterInput,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.status = status
        self.walletConnectModelFactory = walletConnectModelFactory
        self.viewModelFactory = viewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.logger = logger
        self.interactor = interactor
        self.router = router
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        switch status {
        case let .proposal(proposal):
            setOptionalChains()
            provideProposalSessionViewModel(proposal: proposal)
        case let .active(session):
            provideActiveSessionViewModel(session: session)
        }
    }

    private func provideProposalSessionViewModel(proposal: Session.Proposal) {
        guard chains.isNotEmpty, wallets.isNotEmpty else {
            return
        }
        do {
            let rebuiltModel = try viewModelFactory.buildProposalSessionViewModel(
                proposal: proposal,
                chains: chains,
                wallets: wallets,
                locale: selectedLocale
            )
            let viewModel = reviewed(rebuiltModel.preservingWalletSelection(from: viewModel))
            DispatchQueue.main.async {
                guard !self.actionState.isDismissed else { return }
                self.view?.didReceive(viewModel: viewModel)
            }
            self.viewModel = viewModel
        } catch {
            logger.customError(error)
            handle(error: error)
        }
    }

    private func provideActiveSessionViewModel(session: Session) {
        guard chains.isNotEmpty, wallets.isNotEmpty else {
            return
        }
        do {
            let refreshed = try viewModelFactory.buildActiveSessionViewModel(
                session: session,
                chains: chains,
                wallets: wallets,
                locale: selectedLocale
            )
            let viewModel = reviewed(refreshed)
            DispatchQueue.main.async {
                self.view?.didReceive(viewModel: viewModel)
            }
            self.viewModel = viewModel
        } catch {
            logger.customError(error)
            handle(error: error)
        }
    }

    private func provideTappedViewModel(at indexPath: IndexPath) {
        guard
            let cells = viewModel?.cells,
            let updatedViewModel = viewModelFactory.didTapOn(indexPath, cells: cells)
        else {
            return
        }

        let refreshed = reviewed(updatedViewModel)
        view?.didReceive(viewModel: refreshed)
        viewModel = refreshed
    }

    private func reviewed(_ original: WalletConnectProposalViewModel) -> WalletConnectProposalViewModel {
        var model = original
        let ids = Set(model.selectedWalletIds ?? [])
        model.review = WalletConnectPermissionReview.make(
            status: status,
            verification: viewModelFactory.verification,
            wallets: wallets.filter { ids.contains($0.metaId) },
            chains: chains,
            optionalChainIds: optionalChainsIds,
            locale: selectedLocale
        )
        return model
    }
}

private extension WalletConnectProposalPresenter {
    func submitReject(validationId: UUID? = nil) {
        guard let proposal = status.proposal else { return }
        let id: UUID
        if let validationId = validationId {
            guard actionState.claimValidation(validationId) else { return }
            id = validationId
        } else {
            guard let reservedId = actionState.begin(validating: false) else { return }
            id = reservedId
        }
        performReject(proposal: proposal, id: id)
    }

    func performReject(proposal: Session.Proposal, id: UUID) {
        Task { @MainActor in
            do {
                try await interactor.submit(proposalDecision: .reject(proposal: proposal))
                await showAllDone(
                    description: R.string.localizable.commonRejected(preferredLanguages: selectedLocale.rLanguages),
                    id: id
                )
            } catch {
                await handleSubmission(error: error, id: id)
            }
        }
    }

    func submitApprove() {
        guard let proposal = status.proposal, let id = actionState.begin(validating: true) else { return }
        let selectedWallets = wallets.filter { wallet in
            viewModel?.selectedWalletIds?.contains(wallet.metaId) == true
        }
        let selectedChains = chains
        let selectedOptionalChains = optionalChainsIds
        let requiredNamespaces = proposal.requiredNamespaces.map { $0.value }
        let requiredMethods = requiredNamespaces.map { $0.methods }.reduce([], +)
        DataValidationRunner(validators: [
            dataValidatingFactory.validate(
                requiredMethods: requiredMethods,
                view: view,
                locale: selectedLocale,
                onReject: { [weak self] in
                    self?.submitReject(validationId: id)
                }
            )
        ]).runValidation { [weak self] in
            guard let strongSelf = self, strongSelf.actionState.claimValidation(id) else { return }
            Task { @MainActor in
                do {
                    let namespaces = try strongSelf.walletConnectModelFactory.createSessionNamespaces(
                        from: proposal,
                        wallets: selectedWallets,
                        chains: selectedChains,
                        optionalChainIds: selectedOptionalChains
                    )
                    try await strongSelf.interactor.submit(
                        proposalDecision: .approve(proposal: proposal, namespaces: namespaces)
                    )
                    let dApp = proposal.proposer.shownName
                    let description = R.string.localizable
                        .walletConnectConnectionComplete(dApp, preferredLanguages: strongSelf.selectedLocale.rLanguages)
                    await strongSelf.showAllDone(description: description, id: id)
                } catch {
                    await strongSelf.handleSubmission(error: error, id: id)
                }
            }
        }
    }

    func submitDisconnect(topic: String, name: String) {
        guard let id = actionState.begin(validating: false) else { return }
        view?.didStartLoading()
        Task { @MainActor in
            do {
                try await interactor.submitDisconnect(topic: topic)
                let description = R.string.localizable.walletConnectConnectionDissconnected(
                    name, preferredLanguages: selectedLocale.rLanguages
                )
                await showAllDone(description: description, id: id)
            } catch {
                await handleSubmission(error: error, id: id)
            }
        }
    }

    func handleSubmission(error: Error, id: UUID) async {
        await MainActor.run {
            guard actionState.finish(id: id, succeeded: false) else { return }
            logger.customError(error)
            handle(error: error)
        }
    }

    func dismissView() {
        guard actionState.dismiss() else { return }
        router.dismiss(view: view)
    }

    func showRequiredNetworks() {
        guard let proposal = status.proposal else { return }
        let blockchains = proposal.requiredNamespaces.requestedBlockchains
        let requiedChains = walletConnectModelFactory.resolveChains(for: blockchains, chains: chains)

        router.showMultiSelect(
            canSelect: false,
            dataSource: requiedChains,
            selectedChains: requiedChains.map { $0.chainId },
            moduleOutput: self,
            view: view
        )
    }

    func showOptionalNetworks() {
        guard let proposal = status.proposal else { return }
        let blockchains = proposal.optionalNamespaces.or([:]).requestedBlockchains
        let сhains = walletConnectModelFactory.resolveChains(for: blockchains, chains: chains)

        router.showMultiSelect(
            canSelect: true,
            dataSource: сhains,
            selectedChains: optionalChainsIds,
            moduleOutput: self,
            view: view
        )
    }

    func showAllDone(description: String, id: UUID) async {
        await MainActor.run {
            guard actionState.finish(id: id, succeeded: true) else { return }
            view?.didStopLoading()
            router.showAllDone(
                title: R.string.localizable.allDoneAlertAllDoneStub(preferredLanguages: selectedLocale.rLanguages),
                description: description,
                view: view
            ) { [weak self] in
                self?.dismissView()
            }
        }
    }

    func handle(error: Error) {
        var message = error.localizedDescription
        if let error = error as? JSONRPCError {
            message = error.message
        }
        let viewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.commonErrorGeneralTitle(preferredLanguages: selectedLocale.rLanguages),
            message: message,
            actions: [],
            closeAction: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages)
        ) { [weak self] in
            self?.dismissView()
        }
        DispatchQueue.main.async {
            guard !self.actionState.isDismissed else { return }
            self.view?.didStopLoading()
            self.router.present(viewModel: viewModel, from: self.view)
        }
    }

    func setOptionalChains() {
        guard let proposal = status.proposal else { return }
        let optionalBlockchains = proposal.optionalNamespaces.or([:]).requestedBlockchains
        let optionalChains = walletConnectModelFactory.resolveChains(for: optionalBlockchains, chains: chains)
        let availableIds = optionalChains.map { $0.chainId }
        if hasSelectedOptionalChains {
            optionalChainsIds = optionalChainsIds?.filter { availableIds.contains($0) }
        } else {
            optionalChainsIds = availableIds
        }
    }
}

// MARK: - WalletConnectProposalViewOutput

extension WalletConnectProposalPresenter: WalletConnectProposalViewOutput {
    func viewDidDisappear() {
        let rejectionId = actionState.disappear(rejectProposal: status.proposal != nil)
        view?.controller.onInteractionDismiss()
        if let proposal = status.proposal, let id = rejectionId {
            performReject(proposal: proposal, id: id)
        }
    }

    func backButtonDidTapped() {
        dismissView()
    }

    func mainActionButtonDidTapped() {
        switch status {
        case .proposal:
            submitApprove()
        case let .active(session):
            submitDisconnect(topic: session.topic, name: session.peer.shownName)
        }
    }

    func rejectButtonDidTapped() {
        submitReject()
    }

    func didSelectRowAt(_ indexPath: IndexPath) {
        guard let tappedCell = viewModel?.cells[safe: indexPath.row] else {
            return
        }

        switch tappedCell {
        case .dAppInfo:
            break
        case .requiredNetworks:
            showRequiredNetworks()
        case .optionalNetworks:
            showOptionalNetworks()
        case .requiredExpandable, .optionalExpandable, .wallet:
            provideTappedViewModel(at: indexPath)
        }
    }

    func didLoad(view: WalletConnectProposalViewInput) {
        self.view = view
        interactor.setup(with: self)
    }
}

// MARK: - WalletConnectProposalInteractorOutput

extension WalletConnectProposalPresenter: WalletConnectProposalInteractorOutput {
    func didReceive(walletsResult: Result<[MetaAccountModel], Error>) {
        switch walletsResult {
        case let .success(wallets):
            self.wallets = wallets
            provideViewModel()
        case let .failure(failure):
            logger.customError(failure)
        }
    }

    func didReceive(chainsResult: Result<[SSFModels.ChainModel], Error>) {
        switch chainsResult {
        case let .success(chains):
            self.chains = chains
            provideViewModel()
        case let .failure(failure):
            logger.customError(failure)
        }
    }
}

// MARK: - Localizable

extension WalletConnectProposalPresenter: Localizable {
    func applyLocalization() {}
}

extension WalletConnectProposalPresenter: WalletConnectProposalModuleInput {}

// MARK: - MultiSelectNetworksModuleOutput

extension WalletConnectProposalPresenter: MultiSelectNetworksModuleOutput {
    func selectedChain(ids: [SSFModels.ChainModel.Id]?) {
        hasSelectedOptionalChains = true
        optionalChainsIds = ids
        if let current = viewModel {
            let refreshed = reviewed(.init(indexPath: nil, cells: current.cells, expiryDate: current.expiryDate))
            viewModel = refreshed
            view?.didReceive(viewModel: refreshed)
        }
    }
}
