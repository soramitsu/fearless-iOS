import Foundation
import FearlessWalletConnect
import SSFModels

protocol WalletConnectProposalViewModelFactory {
    var verification: WalletConnectVerification? { get }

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

extension WalletConnectProposalViewModelFactory {
    var verification: WalletConnectVerification? { nil }
}

final class WalletConnectProposalViewModelFactoryImpl: WalletConnectProposalViewModelFactory {
    private let walletConnectModelFactory: WalletConnectModelFactory
    private let status: WalletConnectProposalPresenter.SessionStatus
    let verification: WalletConnectVerification?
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
            cellTitle: R.string.localizable.reviewRequiredPermissions(preferredLanguages: locale.rLanguages),
            locale: locale
        )

        let optionalExpandable = try? createProposalPermissionsViewModel(
            from: proposal.optionalNamespaces,
            chains: chains,
            cellTitle: R.string.localizable.reviewOptionalPermissions(preferredLanguages: locale.rLanguages),
            locale: locale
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
            title: session.peer.shownName,
            subtitle: WalletConnectVerification.host(of: session.peer.url)
                ?? R.string.localizable.commonNotAvailableShort(preferredLanguages: locale.rLanguages),
            icon: RemoteImageViewModel(string: session.peer.url)
        )

        guard let requiredExpandable = try createSessionPermissionsViewModel(
            from: session.namespaces,
            signingBlocked: session.requiresReconnect,
            chains: chains,
            cellTitle: R.string.localizable.reviewPermissions(preferredLanguages: locale.rLanguages),
            locale: locale
        ) else {
            throw AutoNamespacesError.requiredChainsNotSatisfied
        }

        // Only the accounts in the actual grant identify connected wallets, including optional networks.
        let sessionWallets = wallets.filter { wallet in
            session.accounts.contains { account in
                guard let chain = try? walletConnectModelFactory.resolveChain(for: account.blockchain, chains: chains),
                      let address = wallet.fetch(for: chain.accountRequest())?.toAddress() else { return false }
                return account.blockchain.namespace == "eip155"
                    ? address.caseInsensitiveCompare(account.address) == .orderedSame
                    : address == account.address
            }
        }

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
            title: proposal.proposer.shownName,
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
        let blockchains = namespaces.requestedBlockchains

        let resolvedChains = walletConnectModelFactory.resolveChains(for: blockchains, chains: chains)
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
        cellTitle: String,
        locale: Locale
    ) throws -> WalletConnectProposalCellModel.ExpandableViewModel? {
        guard let namespaces = namespaces else {
            return nil
        }
        let blockchains = namespaces.requestedBlockchains

        let resolvedChains = walletConnectModelFactory.resolveChains(
            for: blockchains,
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
            methods: siteText(methods),
            events: siteText(events),
            isExpanded: false,
            scope: namespaces.keys.sorted().compactMap { key in
                guard let namespace = namespaces[key] else { return nil }
                return WalletConnectPermissionReview.scope(
                    key, chains: namespace.coveredChains(key: key), methods: namespace.methods, events: namespace.events, locale: locale
                )
            }.joined(separator: "\n")
        )
    }

    private func createSessionPermissionsViewModel(
        from namespaces: [String: SessionNamespace],
        signingBlocked: Bool,
        chains: [ChainModel],
        cellTitle: String,
        locale: Locale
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
            methods: siteText(methods),
            events: siteText(events),
            isExpanded: false,
            scope: namespaces.keys.sorted().compactMap { key in
                guard let namespace = namespaces[key] else { return nil }
                return WalletConnectPermissionReview.scope(
                    key, chains: namespace.chains ?? namespace.accounts.map(\.blockchain),
                    methods: namespace.methods, events: namespace.events, locale: locale, signingBlocked: signingBlocked
                )
            }.joined(separator: "\n")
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
}

/// Presentation only. The approval path still validates the proposal and builds a fresh grant.
struct WalletConnectPermissionReview {
    let title: String
    let boundary: String
    let site: String?
    let groups: [String]
    let expiry: String?
    let warning: String?

    static func scope(
        _ key: String, chains: [Blockchain], methods: Set<String>, events: Set<String>, locale: Locale,
        signingBlocked: Bool = false
    ) -> String {
        let networkIDs = Set(chains.map(\.absoluteString)).sorted()
        let header = siteText(([key] + networkIDs).joined(separator: " · "))
        let explanation = capabilities(methods: signingBlocked ? [] : methods, events: events, locale: locale)
        let technical = siteText(methods.union(events).sorted().map(\.debugDescription).joined(separator: ", "))
        return ([header] + explanation + [technical]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func capabilities(methods: Set<String>, events: Set<String>, locale: Locale) -> [String] {
        var keys = Set<String>()
        for method in methods {
            switch WalletConnectMethod(rawValue: method) {
            case .ethereumPersonalSign, .polkadotSignMessage: keys.insert("message")
            case .ethereumSignTypeData, .ethereumSignTypeDataV4: keys.insert("typed")
            case .ethereumSignTransaction, .polkadotSignTransaction: keys.insert("transaction")
            case .ethereumSendTransaction: keys.insert("send")
            case .none: break
            }
        }
        if events.contains("accountsChanged") { keys.insert("accounts") }
        if events.contains("chainChanged") { keys.insert("network") }
        return keys.sorted().map { PortfolioStrings.text("connection.review." + $0, locale: locale) }
    }

    static func make(
        status: WalletConnectProposalPresenter.SessionStatus,
        verification: WalletConnectVerification?,
        wallets: [MetaAccountModel],
        chains: [ChainModel],
        optionalChainIds: [ChainModel.Id]?,
        locale: Locale
    ) -> WalletConnectPermissionReview {
        func text(_ key: String) -> String { PortfolioStrings.text("connection.review." + key, locale: locale) }
        let title: String
        let site: String?
        let boundary: String
        let namespaces: [String: SessionNamespace]
        let expiry: Date?
        let expiryLabel: String
        var warnings = [String]()
        var signingBlocked = false
        let resolver = WalletConnectModelFactoryImpl()
        switch status {
        case let .proposal(proposal):
            title = text("sharing")
            boundary = text("boundary")
            expiry = proposal.expiryDate
            expiryLabel = text("request.expiry")
            let trust = verification ?? .unverified
            site = trust.website(claimed: proposal.proposer.url).map { $0 + " · " + trust.title(for: locale) }
            if let warning = trust.warning(for: locale) { warnings.append(warning) }
            // Use the same pure namespace builder as the production approval path, with its exact selection.
            let preview = wallets.isEmpty ? nil : try? resolver.createSessionNamespaces(
                from: proposal, wallets: wallets, chains: chains, optionalChainIds: optionalChainIds
            )
            namespaces = preview ?? [:]
            if wallets.isEmpty { warnings.append(text("select")) }
            else if preview == nil { warnings.append(text("unavailable")) }
        case let .active(session):
            signingBlocked = session.requiresReconnect
            title = text(signingBlocked ? "reconnect" : "shared")
            site = (verification ?? .unverified).website(claimed: session.peer.url)
            boundary = signingBlocked ? text("disconnect") : text("boundary") + " " + text("disconnect")
            expiry = session.expiryDate
            expiryLabel = R.string.localizable.commonExpiry(preferredLanguages: locale.rLanguages)
            namespaces = session.namespaces
            if signingBlocked { warnings.append(text("limited")) }
            if let warning = verification?.warning(for: locale) { warnings.append(warning) }
            if verification == nil { warnings.append(text("saved.site")) }
        }

        var groups = [String]()
        var unknown = Set<String>()
        for key in namespaces.keys.sorted() {
            guard let namespace = namespaces[key] else { continue }
            var lines = Set(namespace.accounts.map { account in
                let chain = try? resolver.resolveChain(for: account.blockchain, chains: chains)
                let id = account.blockchain.absoluteString
                let name = chain.map { "\($0.name) (\(id))" } ?? id
                return "\(name)\n\(account.address)"
            }).sorted()
            if lines.isEmpty { lines.append(text("no.account")) }
            let permissions = capabilities(methods: signingBlocked ? [] : namespace.methods, events: namespace.events, locale: locale)
            lines += permissions.map { "• " + $0 }
            groups.append(lines.joined(separator: "\n"))
            unknown.formUnion(namespace.methods.filter { WalletConnectMethod(rawValue: $0) == nil })
            unknown.formUnion(namespace.events.subtracting(["accountsChanged", "chainChanged"]))
        }
        if groups.isEmpty, warnings.isEmpty { warnings.append(text("no.account")) }
        if !unknown.isEmpty {
            warnings.append(text("unknown") + "\n" + siteText(unknown.sorted().map(\.debugDescription).joined(separator: ", ")))
        }
        return .init(
            title: title, boundary: boundary, site: site, groups: groups,
            expiry: expiry.map { expiryLabel + " · " + DateFormatter.connectionExpiry.value(for: locale).string(from: $0) },
            warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        )
    }
}
