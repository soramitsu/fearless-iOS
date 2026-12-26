import Foundation
import FearlessWalletConnect
import SSFModels

protocol WalletConnectProposalViewModelFactory {
    func buildProposalSessionViewModel(
        proposal: Session.Proposal,
        chains: [ChainModel],
        wallets: [MetaAccountModel],
        locale: Locale
    ) throws -> WalletConnectProposalViewModel

    func buildActiveSessionViewModel(
        session: Session,
        chains: [ChainModel],
        wallets: [MetaAccountModel],
        locale: Locale
    ) throws -> WalletConnectProposalViewModel

    func didTapOn(
        _ indexPath: IndexPath,
        cells: [WalletConnectProposalCellModel]
    ) -> WalletConnectProposalViewModel?
}

final class WalletConnectProposalViewModelFactoryImpl: WalletConnectProposalViewModelFactory {
    private let walletConnectModelFactory: WalletConnectModelFactory
    private let status: WalletConnectProposalPresenter.SessionStatus
    private let verification: WalletConnectVerification?
    private var activeExpiryDate: String?

    init(
        status: WalletConnectProposalPresenter.SessionStatus,
        verification: WalletConnectVerification? = nil,
        walletConnectModelFactory: WalletConnectModelFactory
    ) {
        self.status = status
        self.verification = verification
        self.walletConnectModelFactory = walletConnectModelFactory
    }

    func buildProposalSessionViewModel(
        proposal: Session.Proposal,
        chains: [ChainModel],
        wallets: [MetaAccountModel],
        locale: Locale
    ) throws -> WalletConnectProposalViewModel {
        let dApp = createDAppViewModel(from: proposal, locale: locale)

        let requiredNetworks = try createNetworksViewModel(
            from: proposal.requiredNamespaces,
            chains: chains,
            title: R.string.localizable.requiredNetworks(preferredLanguages: locale.rLanguages),
            isRequired: true
        )

        let optionalNetworks = try? createNetworksViewModel(
            from: proposal.optionalNamespaces,
            chains: chains,
            title: R.string.localizable.optionalNetworks(preferredLanguages: locale.rLanguages),
            isRequired: false
        )

        let requiredExpandable = try createProposalPermissionsViewModel(
            from: proposal.requiredNamespaces,
            chains: chains,
            cellTitle: R.string.localizable.reviewRequiredPermissions(preferredLanguages: locale.rLanguages)
        )

        let optionalExpandable = try? createProposalPermissionsViewModel(
            from: proposal.optionalNamespaces,
            chains: chains,
            cellTitle: R.string.localizable.reviewOptionalPermissions(preferredLanguages: locale.rLanguages)
        )

        let walletCellViewModels = createWalletsCellModels(from: wallets, forActiveSession: false)

        // What WalletConnect Verify reports about the app, right below it.
        let verificationCell = verification.map { verification in
            WalletConnectProposalCellModel.dAppInfo(
                WalletConnectProposalCellModel.DetailsViewModel(
                    title: R.string.localizable.walletConnectVerifyTitle(preferredLanguages: locale.rLanguages),
                    subtitle: verification.title(for: locale),
                    icon: nil
                )
            )
        }

        let infoCells = [
            WalletConnectProposalCellModel.dAppInfo(dApp),
            verificationCell,
            WalletConnectProposalCellModel(requiredNetworksViewModel: requiredNetworks),
            WalletConnectProposalCellModel(requiredExpandableViewModel: requiredExpandable),
            WalletConnectProposalCellModel(optionalNetworksCaseViewModel: optionalNetworks),
            WalletConnectProposalCellModel(optionalNetworkExpadableViewModel: optionalExpandable)
        ].compactMap { $0 }

        let cells = [infoCells, walletCellViewModels].reduce([], +)

        return WalletConnectProposalViewModel(
            indexPath: nil,
            cells: cells,
            expiryDate: nil
        )
    }

    func buildActiveSessionViewModel(
        session: Session,
        chains: [ChainModel],
        wallets: [MetaAccountModel],
        locale: Locale
    ) throws -> WalletConnectProposalViewModel {
        let dApp = WalletConnectProposalCellModel.DetailsViewModel(
            title: session.peer.name,
            subtitle: WalletConnectVerification.host(of: session.peer.url)
                ?? R.string.localizable.commonNotAvailableShort(preferredLanguages: locale.rLanguages),
            icon: RemoteImageViewModel(string: session.peer.url)
        )

        guard let requiredExpandable = try createSessionPermissionsViewModel(
            from: session.namespaces,
            chains: chains,
            cellTitle: R.string.localizable.reviewPermissions(preferredLanguages: locale.rLanguages)
        ) else {
            throw AutoNamespacesError.requiredChainsNotSatisfied
        }

        let blockchains = Set(session.requiredNamespaces.map { $0.value }.compactMap { $0.chains }.reduce([], +))
        let sessionWallets = try findWallets(
            for: session.accounts.map { $0.address },
            blockchains: blockchains,
            wallets: wallets,
            chains: chains
        )

        let infoCells = [
            WalletConnectProposalCellModel.dAppInfo(dApp),
            WalletConnectProposalCellModel.requiredExpandable(requiredExpandable)
        ].compactMap { $0 }

        let walletCellViewModels = createWalletsCellModels(from: sessionWallets, forActiveSession: true)
        let cells = [infoCells, walletCellViewModels].reduce([], +)

        let dateString = DateFormatter.connectionExpiry.value(for: locale).string(from: session.expiryDate)
        activeExpiryDate = dateString

        return WalletConnectProposalViewModel(
            indexPath: nil,
            cells: cells,
            expiryDate: dateString
        )
    }

    func didTapOn(
        _ indexPath: IndexPath,
        cells: [WalletConnectProposalCellModel]
    ) -> WalletConnectProposalViewModel? {
        guard let viewModel = cells[safe: indexPath.row] else {
            return nil
        }

        var updatedCells = cells
        switch viewModel {
        case .dAppInfo, .requiredNetworks, .optionalNetworks:
            return nil
        case let .requiredExpandable(viewModel):
            let toggledViewModel = viewModel.toggle()
            updatedCells[indexPath.row] = .requiredExpandable(toggledViewModel)
        case let .optionalExpandable(viewModel):
            let toggledViewModel = viewModel.toggle()
            updatedCells[indexPath.row] = .optionalExpandable(toggledViewModel)
        case let .wallet(viewModel):
            guard case .proposal = status else {
                return nil
            }
            let toggledViewModel = viewModel.toggle()
            updatedCells[indexPath.row] = .wallet(toggledViewModel)
        }

        return WalletConnectProposalViewModel(
            indexPath: indexPath,
            cells: updatedCells,
            expiryDate: activeExpiryDate
        )
    }

    // MARK: - Private methods

    private func createDAppViewModel(
        from proposal: Session.Proposal, locale: Locale
    ) -> WalletConnectProposalCellModel.DetailsViewModel {
        WalletConnectProposalCellModel.DetailsViewModel(
            title: proposal.proposer.name,
            subtitle: (verification ?? .unverified).website(claimed: proposal.proposer.url)
                ?? R.string.localizable.commonNotAvailableShort(preferredLanguages: locale.rLanguages),
            icon: RemoteImageViewModel(string: proposal.proposer.icons.first)
        )
    }

    private func createNetworksViewModel(
        from namespaces: [String: ProposalNamespace]?,
        chains: [ChainModel],
        title: String,
        isRequired: Bool
    ) throws -> WalletConnectProposalCellModel.DetailsViewModel? {
        guard let namespaces = namespaces else { return nil }
        let blockchains = namespaces
            .map { $0.value }
            .map { $0.chains }
            .compactMap { $0 }
            .reduce([], +)

        let resolvedChains = walletConnectModelFactory.resolveChains(for: Set(blockchains), chains: chains)
        if isRequired, blockchains.count > resolvedChains.count {
            throw AutoNamespacesError.requiredChainsNotSatisfied
        } else if resolvedChains.isEmpty {
            return nil
        }

        let subtitle = resolvedChains
            .map { $0.name }
            .joined(separator: ", ")

        return WalletConnectProposalCellModel.DetailsViewModel(
            title: title,
            subtitle: subtitle,
            icon: nil
        )
    }

    private func createProposalPermissionsViewModel(
        from namespaces: [String: ProposalNamespace]?,
        chains: [ChainModel],
        cellTitle: String
    ) throws -> WalletConnectProposalCellModel.ExpandableViewModel? {
        guard let namespaces = namespaces else {
            return nil
        }
        let blockchains = namespaces
            .map { $0.value }
            .map { $0.chains }
            .compactMap { $0 }
            .reduce([], +)

        let resolvedChains = walletConnectModelFactory.resolveChains(
            for: Set(blockchains),
            chains: chains
        )

        let methods = namespaces
            .map { $0.value }
            .map { $0.methods }
            .reduce([], +)
            .joined(separator: ", ")

        let events = namespaces
            .map { $0.value }
            .map { $0.events }
            .reduce([], +)
            .joined(separator: ", ")

        if methods.isEmpty, events.isEmpty, resolvedChains.isEmpty {
            return nil
        }

        return WalletConnectProposalCellModel.ExpandableViewModel(
            cellTitle: cellTitle,
            chain: resolvedChains.map { $0.name }.joined(separator: ", "),
            methods: methods,
            events: events,
            isExpanded: false
        )
    }

    private func createSessionPermissionsViewModel(
        from namespaces: [String: SessionNamespace],
        chains: [ChainModel],
        cellTitle: String
    ) throws -> WalletConnectProposalCellModel.ExpandableViewModel? {
        let blockchains = namespaces
            .map { $0.value }
            .map { $0.chains }
            .compactMap { $0 }
            .reduce([], +)

        let resolvedChains = walletConnectModelFactory.resolveChains(
            for: Set(blockchains),
            chains: chains
        )

        let methods = namespaces
            .map { $0.value }
            .map { $0.methods }
            .reduce([], +)
            .joined(separator: ", ")

        let events = namespaces
            .map { $0.value }
            .map { $0.events }
            .reduce([], +)
            .joined(separator: ", ")

        return WalletConnectProposalCellModel.ExpandableViewModel(
            cellTitle: cellTitle,
            chain: resolvedChains.map { $0.name }.joined(separator: ", "),
            methods: methods,
            events: events,
            isExpanded: false
        )
    }

    private func createWalletsCellModels(
        from wallets: [MetaAccountModel],
        forActiveSession: Bool
    ) -> [WalletConnectProposalCellModel] {
        wallets.enumerated().map { index, wallet in
            let viewModel = WalletConnectProposalCellModel.WalletViewModel(
                metaId: wallet.metaId,
                walletName: wallet.name,
                isSelected: forActiveSession ? true : index == 0
            )
            return WalletConnectProposalCellModel.wallet(viewModel)
        }
    }

    private func findWallets(
        for addresses: [String],
        blockchains: Set<Blockchain>,
        wallets: [MetaAccountModel],
        chains: [ChainModel]
    ) throws -> [MetaAccountModel] {
        let resolveChains = walletConnectModelFactory.resolveChains(for: blockchains, chains: chains)

        let wallet = wallets.compactMap { wallet in
            let chain = resolveChains.first { chain in
                let accountRequest = chain.accountRequest()
                guard let walletAddress = wallet.fetch(for: accountRequest)?.toAddress() else {
                    return false
                }
                return addresses.contains(walletAddress)
            }
            return chain == nil ? nil : wallet
        }
        return wallet
    }
}
