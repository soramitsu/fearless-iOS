import Foundation
import SoraFoundation
import SoraKeystore
import BigInt
import SSFModels

protocol ChainAssetListViewModelFactoryProtocol {
    func buildViewModel(
        wallet: MetaAccountModel,
        chainAssets: [ChainAsset],
        locale: Locale,
        accountInfos: [ChainAssetKey: AccountInfo?],
        chainsWithIssue: [ChainIssue],
        shouldRunManageAssetAnimate: Bool,
        displayType: AssetListDisplayType,
        chainSettings: [ChainSettings],
        networkFilter: NetworkManagmentFilter?,
        search: String?
    ) -> ChainAssetListViewModel
}

final class ChainAssetListViewModelFactory: ChainAssetListViewModelFactoryProtocol {
    internal let assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol
    private let zeroDefaults: PortfolioZeroDefaultList
    private let testnets: PortfolioTestnetChainList
    private let sendVetoedChainIds: () -> Set<ChainModel.Id>

    /// - Parameter sendVetoedChainIds: read on every build, so a kill switch
    ///   that arrives while the list is open removes the network's zero row.
    init(
        assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        zeroDefaults: PortfolioZeroDefaultList = .bundled,
        testnets: PortfolioTestnetChainList = .bundled,
        sendVetoedChainIds: @escaping () -> Set<ChainModel.Id> = { [] }
    ) {
        self.assetBalanceFormatterFactory = assetBalanceFormatterFactory
        self.zeroDefaults = zeroDefaults
        self.testnets = testnets
        self.sendVetoedChainIds = sendVetoedChainIds
    }

    func buildViewModel(
        wallet: MetaAccountModel,
        chainAssets: [ChainAsset],
        locale: Locale,
        accountInfos: [ChainAssetKey: AccountInfo?],
        chainsWithIssue: [ChainIssue],
        shouldRunManageAssetAnimate: Bool,
        displayType: AssetListDisplayType,
        chainSettings: [ChainSettings],
        networkFilter: NetworkManagmentFilter?,
        search: String?
    ) -> ChainAssetListViewModel {
        let displayedChainAssets = filterChainAssets(
            with: networkFilter,
            chainAssets: chainAssets,
            wallet: wallet,
            search: search
        )
        let sectionChainAssets = filterChainAssets(
            with: networkFilter,
            chainAssets: chainAssets,
            wallet: wallet,
            search: nil
        )
        let visibility = PortfolioVisibilityContext(
            wallet: wallet,
            accountInfos: accountInfos,
            networkFilter: networkFilter,
            zeroDefaults: zeroDefaults,
            testnets: testnets,
            sendVetoedChainIds: sendVetoedChainIds()
        )
        let placements = Dictionary(
            sectionChainAssets.map { ($0.chainAssetId, visibility.placement(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        let enabledChainAssets = portfolioAssets(
            from: displayedChainAssets,
            placements: placements
        )

        let chainAssetCellModels: [ChainAccountBalanceCellViewModel] = enabledChainAssets.compactMap { chainAsset in
            let metadataTrust = AssetTrustResolver.metadataTrust(for: chainAsset)
            let accountInfo = wallet.fetch(for: chainAsset.chain.accountRequest()).flatMap { account in
                accountInfos[chainAsset.uniqueKey(accountId: account.accountId)] ?? nil
            }
            let value = portfolioValue(
                for: chainAsset,
                accountInfo: accountInfo,
                wallet: wallet,
                testnets: testnets
            )
            // Only counted holdings show a price: unverified, untrusted, unpriced
            // and testnet assets add no fiat.
            let priceData = value.role == .counted
                ? AssetTrustResolver.trustedPrice(for: chainAsset, currency: wallet.selectedCurrency)
                : nil

            return buildChainAccountBalanceCellViewModel(
                chainAssets: [chainAsset],
                chainAsset: chainAsset,
                value: value,
                metadataTrust: metadataTrust,
                priceData: priceData,
                accountInfos: accountInfos,
                locale: locale,
                wallet: wallet,
                chainsWithIssue: chainsWithIssue,
                displayType: displayType
            )
        }
        let networkSections = buildNetworkSections(
            cells: chainAssetCellModels,
            sectionChainAssets: sectionChainAssets,
            catalogChainAssets: chainAssets,
            accountInfos: accountInfos,
            placements: placements,
            visibility: visibility,
            wallet: wallet,
            locale: locale
        )

        // Nothing is stored for Auto assets, so "cold" means no balance has
        // arrived yet rather than no preference written.
        let isColdBoot = !accountInfos.values.contains { $0 != nil }
        let shouldRunManageAssetAnimate = shouldRunManageAssetAnimate && !isColdBoot

        let displayState: AssetListState = createDisplayState(
            wallet: wallet,
            displayType: displayType,
            chainAssets: displayedChainAssets,
            chainsWithIssue: chainsWithIssue,
            chainSettings: chainSettings,
            shouldRunManageAssetAnimate: shouldRunManageAssetAnimate,
            cells: chainAssetCellModels
        )
        // The header total is wallet-wide, so what it leaves out is counted over the
        // whole catalog, whatever the network filter shows.
        let exclusions = displayType == .search ? PortfolioExclusions() : portfolioTotals(
            for: chainAssets,
            accountInfos: accountInfos,
            wallet: wallet,
            testnets: testnets
        ).exclusions
        let viewModel = ChainAssetListViewModel(
            displayState: displayState,
            networkSections: networkSections,
            exclusions: Self.exclusionCaptions(for: exclusions),
            hiddenFundsNotice: Self.hiddenFundsNotice(for: exclusions, walletId: wallet.metaId)
        )
        return viewModel
    }

    // MARK: - Private methods

    /// A Bitcoin, Solana or Taira row without its account: tapping it sets the account up,
    /// or explains why this wallet cannot hold one and leads to the wallet list.
    private func isAccountlessAppOwnedChain(
        _ chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) -> Bool {
        PortfolioVisibilityContext.lacksAppOwnedAccount(chainAsset, wallet: wallet)
    }

    private func isTaira(_ chain: ChainModel) -> Bool {
        UniversalWalletChainAccountSupport.chainId(
            chain.chainId,
            matches: UniversalWalletRegistry.taira.chainId
        )
    }

    private func portfolioAssets(
        from chainAssets: [ChainAsset],
        placements: [ChainAssetId: PortfolioPlacement]
    ) -> [ChainAsset] {
        let isShadowMode = MultiChainFeaturePolicy.current.assetDiscoveryShadowMode

        return chainAssets.filter { chainAsset in
            switch placements[chainAsset.chainAssetId] {
            case .visible:
                return true
            case .detected:
                // Shadow mode keeps unverified Auto holdings out of the list;
                // an explicit Show still lists them (placement `.visible`).
                return !isShadowMode
            case .hidden, .zeroCollapsed, .none:
                return false
            }
        }
        .sorted {
            ($0.chain.name, $0.asset.symbolUppercased, $0.identifier) <
                ($1.chain.name, $1.asset.symbolUppercased, $1.identifier)
        }
    }

    private func buildNetworkSections(
        cells: [ChainAccountBalanceCellViewModel],
        sectionChainAssets: [ChainAsset],
        catalogChainAssets: [ChainAsset],
        accountInfos: [ChainAssetKey: AccountInfo?],
        placements: [ChainAssetId: PortfolioPlacement],
        visibility: PortfolioVisibilityContext,
        wallet: MetaAccountModel,
        locale: Locale
    ) -> [AssetNetworkSectionViewModel] {
        let groupedCells = Dictionary(grouping: cells) { $0.chainAsset.chain.chainId }
        let catalogByChain = Dictionary(grouping: catalogChainAssets) { $0.chain.chainId }
        let sectionAssetsByChain = Dictionary(grouping: sectionChainAssets) { $0.chain.chainId }

        return sectionAssetsByChain.compactMap { chainId, sectionAssets -> (Bool, Decimal, String, [AssetNetworkSectionViewModel])? in
            guard let chain = sectionAssets.first?.chain else {
                return nil
            }

            let cells = groupedCells[chainId] ?? []
            let detectedCells = cells.filter { cell in
                guard cell.metadataTrust.trust != .verified else {
                    return false
                }

                return AssetVisibilityPreferenceStore.preference(
                    walletId: wallet.metaId,
                    assetKey: cell.chainAsset.assetKey
                ) == .auto
            }
            let detectedAssetKeys = Set(detectedCells.map { $0.chainAsset.assetKey })
            let visibleCells = cells.filter { !detectedAssetKeys.contains($0.chainAsset.assetKey) }
            // A testnet header stays out of the default list like its rows.
            let hidesNetwork = visibility.hidesNetworkByDefault(chain)
            let chainAccount = wallet.fetch(for: chain.accountRequest())
            let fundedAssets: [(ChainAsset, AccountInfo)] = (catalogByChain[chainId] ?? []).compactMap { chainAsset in
                guard let chainAccount,
                      let accountInfo = accountInfos[chainAsset.uniqueKey(accountId: chainAccount.accountId)] ?? nil,
                      accountInfo.data.total > 0 else {
                    return nil
                }
                return (chainAsset, accountInfo)
            }
            // Hidden holdings are reported under the list ("N hidden assets not
            // included"), so they keep no bare network header.
            let hasPositiveHolding = !hidesNetwork && fundedAssets.contains { chainAsset, _ in
                AssetVisibilityPreferenceStore.preference(
                    walletId: wallet.metaId,
                    assetKey: chainAsset.assetKey
                ) != .hidden
            }
            let hasDefaultRow = sectionAssets.contains { placements[$0.chainAssetId] == .visible }

            guard cells.isNotEmpty || hasPositiveHolding || hasDefaultRow else {
                return nil
            }
            // The header's set: total balance × trusted price of holdings neither hidden,
            // nor on a testnet, nor unverified, so the rows add up to the header.
            let subtotal = fundedAssets.reduce(Decimal.zero) { result, holding in
                let value = portfolioValue(
                    for: holding.0,
                    accountInfo: holding.1,
                    wallet: wallet,
                    testnets: testnets
                )
                return value.role == .counted ? result + value.fiat : result
            }
            let formattedSubtotal = subtotal > .zero
                ? fiatFormatter(for: wallet.selectedCurrency, locale: locale).stringFromDecimal(subtotal)
                : nil
            let scanState = NetworkScanStateStore.state(for: chain, walletId: wallet.metaId)
            let mainSection = AssetNetworkSectionViewModel(
                id: chain.chainId,
                chainId: chain.chainId,
                kind: .assets,
                networkName: chain.name,
                ecosystemName: ecosystemName(for: chain),
                address: UniversalWalletAccountAddressResolver.address(
                    for: chain,
                    wallet: wallet
                ) ?? wallet.fetch(for: chain.accountRequest())?.toAddress(),
                fiatSubtotal: formattedSubtotal,
                syncStatus: scanState.attentionText,
                detectedCount: detectedCells.count,
                rows: visibleCells.sorted {
                    ($0.chainAsset.asset.symbolUppercased, $0.chainAsset.identifier) <
                        ($1.chainAsset.asset.symbolUppercased, $1.chainAsset.identifier)
                }
            )
            let detectedSection = detectedCells.isEmpty ? nil : AssetNetworkSectionViewModel(
                id: [chain.chainId, "detected"].joined(separator: ":"),
                chainId: chain.chainId,
                kind: .detected,
                networkName: chain.name,
                ecosystemName: ecosystemName(for: chain),
                address: nil,
                fiatSubtotal: nil,
                syncStatus: scanState.attentionText,
                detectedCount: detectedCells.count,
                rows: detectedCells.sorted {
                    ($0.chainAsset.asset.symbolUppercased, $0.chainAsset.identifier) <
                        ($1.chainAsset.asset.symbolUppercased, $1.chainAsset.identifier)
                }
            )
            return (subtotal > .zero, subtotal, chain.name, [mainSection, detectedSection].compactMap { $0 })
        }
        .sorted { lhs, rhs in
            if lhs.0 != rhs.0 {
                return lhs.0 && !rhs.0
            }
            if lhs.0, lhs.1 != rhs.1 {
                return lhs.1 > rhs.1
            }

            return lhs.2.localizedCaseInsensitiveCompare(rhs.2) == .orderedAscending
        }
        .flatMap { $0.3 }
    }

    private func ecosystemName(for chain: ChainModel) -> String {
        let chainId = chain.chainId.lowercased()

        if chain.isTonCompatibilityChain || chainId.hasPrefix("ton:") {
            return "TON"
        } else if chainId.hasPrefix("bitcoin:") {
            return "Bitcoin"
        } else if chainId.hasPrefix("solana:") {
            return "Solana"
        } else if chainId.hasPrefix("iroha") || chainId.hasPrefix("sora:nexus") {
            return "Iroha"
        } else if chain.isEthereumBased {
            return "EVM"
        } else {
            return "Substrate"
        }
    }

    private func createDisplayState(
        wallet: MetaAccountModel,
        displayType: AssetListDisplayType,
        chainAssets: [ChainAsset],
        chainsWithIssue: [ChainIssue],
        chainSettings: [ChainSettings],
        shouldRunManageAssetAnimate: Bool,
        cells: [ChainAccountBalanceCellViewModel]
    ) -> AssetListState {
        switch displayType {
        case .chain:
            if chainAssets.count == 1,
               let chainAsset = chainAssets.first,
               isAccountlessAppOwnedChain(chainAsset, wallet: wallet) {
                let chain = chainAsset.chain
                return .chainHasAccountIssue(chain: chain)
            }
            if cells.isEmpty {
                return .allIsHidden
            }
            guard chainAssets.count == 1, let chain = chainAssets.first?.chain else {
                return .defaultList(cells: cells, withAnimate: shouldRunManageAssetAnimate)
            }

            let hasIssuesCkeckResult = checkHasIssue(
                chain: chain,
                wallet: wallet,
                chainsWithIssue: chainsWithIssue,
                chainSettings: chainSettings
            )
            if hasIssuesCkeckResult.hasAccountIssue {
                return .chainHasAccountIssue(chain: chain)
            } else if hasIssuesCkeckResult.hasNetworkIssue {
                return .chainHasNetworkIssue(chain: chain)
            } else {
                return .defaultList(cells: cells, withAnimate: shouldRunManageAssetAnimate)
            }
        case .assetChains:
            return .defaultList(cells: cells, withAnimate: shouldRunManageAssetAnimate)
        case .search:
            return .search(cells: cells)
        }
    }

    private func buildChainAccountBalanceCellViewModel(
        chainAssets: [ChainAsset],
        chainAsset: ChainAsset,
        value: PortfolioHoldingValue,
        metadataTrust: AssetMetadataTrustInfo,
        priceData: PriceData?,
        accountInfos: [ChainAssetKey: AccountInfo?],
        locale: Locale,
        wallet: MetaAccountModel,
        chainsWithIssue: [ChainIssue],
        displayType: AssetListDisplayType
    ) -> ChainAccountBalanceCellViewModel? {
        let priceAttributedString = getPriceAttributedString(
            priceData: priceData,
            locale: locale,
            currency: wallet.selectedCurrency
        ) ?? noPriceAttributedString(for: value)
        let options = buildChainOptionsViewModel(chainAsset: chainAsset)

        let chainsAssetsWithBalance = chainAssets.filter { chainAsset in
            if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId,
               let accountInfo = accountInfos[chainAsset.uniqueKey(accountId: accountId)] {
                return getPortfolioBalance(for: chainAsset, accountInfo: accountInfo) != Decimal.zero
            }
            return false
        }

        // The row shows the total balance (free + reserved), so staked and locked funds
        // have a row and add up to the header; Transferable follows when it differs.
        let totalAssetBalance = amountString(value.amount, locale: locale)
        let transferableAmount = amountString(value.transferable, locale: locale)
        let transferableString = transferableAmount == totalAssetBalance ? nil : String(
            format: NSLocalizedString(
                "portfolio.asset.transferable",
                value: "Transferable %@",
                comment: "Portfolio row: the part of the balance that can be sent now"
            ),
            transferableAmount ?? "0"
        )

        let totalFiatBalance = value.role == .counted && !value.fiat.isZero
            ? fiatFormatter(for: wallet.selectedCurrency, locale: locale).stringFromDecimal(value.fiat)
            : nil

        var haveBalance: Bool = false
        chainAssets.forEach { chainAsset in
            if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId,
               accountInfos[chainAsset.uniqueKey(accountId: accountId)] != nil {
                haveBalance = true
            }
        }

        let notUtilityChainsWithBalance = chainsAssetsWithBalance.filter { $0 != chainAsset }
        let shownChainAssetsIconsArray = notUtilityChainsWithBalance.map { $0.chain.icon }.filter { $0 != chainAsset.chain.icon }
        let chainImages = Array(Set(shownChainAssetsIconsArray))
            .map { $0.map { RemoteImageViewModel(url: $0) }}
            .compactMap { $0 }
        let mainChainImageUrl = chainAsset.chain.icon.map { RemoteImageViewModel(url: $0) }

        let chainIconsViewModel = ChainCollectionViewModel(
            maxImagesCount: 5,
            chainImages: chainImages.sorted(by: { $0.url.absoluteString > $1.url.absoluteString }) + [mainChainImageUrl]
        )

        var isColdBoot = !haveBalance
        chainsWithIssue.forEach { issue in
            switch issue {
            case .network:
                break
            case let .missingAccount(chains):
                let unusedChains = wallet.unusedChainIds ?? []
                let isMissingAccount = chains.first(where: { !unusedChains.contains($0.chainId) }) != nil
                isColdBoot = !isMissingAccount
            }
        }

        if isAccountlessAppOwnedChain(chainAsset, wallet: wallet) {
            // Account setup is actionable, not a balance request in flight.
            isColdBoot = false
        }

        let viewModel = ChainAccountBalanceCellViewModel(
            assetContainsChainAssets: chainAssets,
            chainIconViewViewModel: chainIconsViewModel,
            chainAsset: chainAsset,
            metadataTrust: metadataTrust,
            assetName: chainAsset.asset.name,
            assetInfo: chainAsset.asset.displayInfo(with: chainAsset.chain.icon),
            imageViewModel: (chainAsset.asset.icon ?? chainAsset.chain.icon).map { buildRemoteImageViewModel(url: $0) },
            balanceString: .init(
                value: .text(totalAssetBalance),
                isUpdated: true
            ),
            priceAttributedString: .init(
                value: .attributed(priceAttributedString),
                isUpdated: true
            ),
            totalAmountString: .init(
                value: .text(totalFiatBalance),
                isUpdated: true
            ),
            options: options,
            isColdBoot: isColdBoot,
            locale: locale,
            hideButtonIsVisible: displayType == AssetListDisplayType.chain || metadataTrust.trust != .verified,
            swipeActionsEnabled: !isAccountlessAppOwnedChain(chainAsset, wallet: wallet) &&
                wallet.fetch(for: chainAsset.chain.accountRequest()) != nil &&
                !isTaira(chainAsset.chain),
            transferableString: transferableString
        )

        return viewModel
    }

    /// The amount as rows have always shown it: three decimals, or "0".
    private func amountString(_ amount: Decimal, locale: Locale) -> String? {
        let digits = amount > 0 ? 3 : 0
        return amount.toString(locale: locale, minimumDigits: digits, maximumDigits: digits)
    }

    /// Why a row has no fiat: test tokens have no value, and a verified holding
    /// without a trusted price says so.
    private func noPriceAttributedString(for value: PortfolioHoldingValue) -> NSAttributedString? {
        let text: String
        switch value.role {
        case .testnet:
            text = NSLocalizedString(
                "portfolio.asset.testnet_no_value",
                value: "No value",
                comment: "Portfolio row of a testnet token"
            )
        case .unpriced where value.isFunded:
            text = NSLocalizedString(
                "portfolio.asset.price_unavailable",
                value: "Price unavailable",
                comment: "Portfolio row of a funded asset without a trusted price"
            )
        case .counted, .hidden, .unpriced, .unverified:
            return nil
        }

        guard let color = R.color.colorLightGray() else {
            return NSAttributedString(string: text)
        }
        return NSAttributedString(string: text, attributes: [.foregroundColor: color])
    }
}

// MARK: - What the header total leaves out

extension ChainAssetListViewModelFactory {
    /// Hides the previous version kept (4.0.4 TON wallets) on assets that now hold funds, until
    /// the user reviews them or keeps them hidden. Hides made in this version need no notice:
    /// the caption under the list labels them.
    static func hiddenFundsNotice(
        for exclusions: PortfolioExclusions,
        walletId: MetaAccountId,
        userDefaults: UserDefaults = .standard
    ) -> PortfolioHiddenFundsNotice? {
        let hiddenInPreviousVersion = AssetVisibilityPreferenceStore.hiddenInPreviousVersion(
            walletId: walletId,
            userDefaults: userDefaults
        )
        let reviewed = AssetVisibilityPreferenceStore.reviewedHiddenFunds(
            walletId: walletId,
            userDefaults: userDefaults
        )
        let assetKeys = exclusions.hiddenFundedAssetKeys.filter {
            hiddenInPreviousVersion.contains($0) && !reviewed.contains($0)
        }
        guard !assetKeys.isEmpty else {
            return nil
        }

        let format = assetKeys.count == 1
            ? NSLocalizedString(
                "portfolio.hidden_funds.title.one",
                value: "%d hidden asset holds funds",
                comment: "Notice above the portfolio"
            )
            : NSLocalizedString(
                "portfolio.hidden_funds.title.other",
                value: "%d hidden assets hold funds",
                comment: "Notice above the portfolio"
            )
        return PortfolioHiddenFundsNotice(
            assetKeys: assetKeys,
            title: String(format: format, assetKeys.count),
            message: NSLocalizedString(
                "portfolio.hidden_funds.message",
                value: "Hidden assets are not included in your total. Review them, or keep them hidden.",
                comment: "Notice above the portfolio"
            )
        )
    }

    /// The labels under the list for what the header total leaves out (portfolio
    /// contract §3 and §9), in the extension's order.
    static func exclusionCaptions(for exclusions: PortfolioExclusions) -> [PortfolioExclusionCaption] {
        [
            hiddenAssetsCaption(count: exclusions.hiddenCount),
            testnetAssetsCaption(count: exclusions.testnetCount),
            unpricedAssetsCaption(count: exclusions.unpricedCount),
            exclusions.poolStakesExcluded ? PortfolioExclusionCaption(
                kind: .poolStakes,
                text: NSLocalizedString(
                    "portfolio.exclusions.pool_stakes",
                    value: "Pool stakes not included",
                    comment: "Under the portfolio"
                )
            ) : nil
        ].compactMap { $0 }
    }

    private static func hiddenAssetsCaption(count: Int) -> PortfolioExclusionCaption? {
        guard count > 0 else {
            return nil
        }

        let format = count == 1
            ? NSLocalizedString(
                "portfolio.exclusions.hidden.one",
                value: "%d hidden asset not included · Manage",
                comment: "Under the portfolio; opens Manage assets"
            )
            : NSLocalizedString(
                "portfolio.exclusions.hidden.other",
                value: "%d hidden assets not included · Manage",
                comment: "Under the portfolio; opens Manage assets"
            )
        return PortfolioExclusionCaption(kind: .hiddenAssets, text: String(format: format, count))
    }

    private static func testnetAssetsCaption(count: Int) -> PortfolioExclusionCaption? {
        guard count > 0 else {
            return nil
        }

        let format = count == 1
            ? NSLocalizedString(
                "portfolio.exclusions.testnet.one",
                value: "%d testnet asset not included · Manage",
                comment: "Under the portfolio; opens Manage assets. Test tokens have no value"
            )
            : NSLocalizedString(
                "portfolio.exclusions.testnet.other",
                value: "%d testnet assets not included · Manage",
                comment: "Under the portfolio; opens Manage assets. Test tokens have no value"
            )
        return PortfolioExclusionCaption(kind: .testnetAssets, text: String(format: format, count))
    }

    private static func unpricedAssetsCaption(count: Int) -> PortfolioExclusionCaption? {
        guard count > 0 else {
            return nil
        }

        let format = count == 1
            ? NSLocalizedString(
                "portfolio.exclusions.unpriced.one",
                value: "%d asset without price not included",
                comment: "Under the portfolio"
            )
            : NSLocalizedString(
                "portfolio.exclusions.unpriced.other",
                value: "%d assets without price not included",
                comment: "Under the portfolio"
            )
        return PortfolioExclusionCaption(kind: .unpricedAssets, text: String(format: format, count))
    }
}

extension ChainAssetListViewModelFactory: RemoteImageViewModelFactoryProtocol {}
extension ChainAssetListViewModelFactory: ChainOptionsViewModelFactoryProtocol {}
extension ChainAssetListViewModelFactory: ChainAssetListBuilder {}

extension ChainAsset {
    func defineEcosystem() -> ChainEcosystem {
        if chain.options?.contains(.ethereum) == true {
            return .ethereum
        }
        if chain.parentId == Chain.polkadot.genesisHash || chain.chainId == Chain.polkadot.genesisHash {
            return .polkadot
        }
        return .kusama
    }

    func isParentChain() -> Bool {
        chain.parentId == nil
    }
}
