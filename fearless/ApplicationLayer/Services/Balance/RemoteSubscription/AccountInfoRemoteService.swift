import Foundation
import SSFStorageQueryKit
import SSFChainRegistry
import SSFNetwork
import SSFModels
import SSFUtils
import RobinHood
import BigInt
import IrohaCrypto
import SoraKeystore

typealias KeychainBitcoinMnemonicProvider = KeychainUniversalWalletMnemonicProvider

final class AccountInfoRemoteServiceDefault: AccountInfoRemoteService {
    private enum ChainKind {
        case substrate
        case ethereum
        case ton
        case bitcoin(UniversalWalletRegistry.BitcoinNetwork)
        case solana(UniversalWalletRegistry.SolanaNetwork)
        case iroha(UniversalWalletRegistry.IrohaNetwork)
    }

    private let ethereumRemoteBalanceFetching: AccountInfoFetchingProtocol?
    private let tonRemoteBalanceFetching: AccountInfoRemoteService?
    private let bitcoinBalanceSync: BitcoinBalanceSyncing?
    private let bitcoinMnemonicProvider: BitcoinMnemonicProviding
    private let solanaBalanceSync: SolanaBalanceSyncing?
    private let irohaToriiClient: IrohaToriiClientProtocol?
    private let dynamicAssetCatalogInjector: DynamicAssetCatalogInjecting?
    private let storagePerformer: SSFStorageQueryKit.StorageRequestPerformer

    init(
        ethereumRemoteBalanceFetching: AccountInfoFetchingProtocol? = nil,
        tonRemoteBalanceFetching: AccountInfoRemoteService? = nil,
        bitcoinBalanceSync: BitcoinBalanceSyncing? = nil,
        bitcoinMnemonicProvider: BitcoinMnemonicProviding = KeychainBitcoinMnemonicProvider(),
        solanaBalanceSync: SolanaBalanceSyncing? = nil,
        irohaToriiClient: IrohaToriiClientProtocol? = IrohaToriiClient(),
        dynamicAssetCatalogInjector: DynamicAssetCatalogInjecting? = nil,
        storagePerformer: SSFStorageQueryKit.StorageRequestPerformer
    ) {
        self.ethereumRemoteBalanceFetching = ethereumRemoteBalanceFetching
        self.tonRemoteBalanceFetching = tonRemoteBalanceFetching
        self.bitcoinBalanceSync = bitcoinBalanceSync
        self.bitcoinMnemonicProvider = bitcoinMnemonicProvider
        self.solanaBalanceSync = solanaBalanceSync
        self.irohaToriiClient = irohaToriiClient
        self.dynamicAssetCatalogInjector = dynamicAssetCatalogInjector
        self.storagePerformer = storagePerformer
    }

    // MARK: - AccountInfoStorageService

    func fetchAccountInfos(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        switch chainKind(for: chain) {
        case .ethereum:
            guard wallet.fetch(for: chain.accountRequest())?.accountId != nil else {
                return emptyAccountInfos(for: chain)
            }
            return try await fetchEthereum(for: chain, wallet: wallet)
        case .ton:
            guard let tonRemoteBalanceFetching else {
                throw ConvenienceError(error: "TON remote fetching unavailable")
            }
            return try await tonRemoteBalanceFetching.fetchAccountInfos(for: chain, wallet: wallet)
        case let .bitcoin(network):
            return try await fetchBitcoin(for: chain, wallet: wallet, network: network)
        case let .solana(network):
            return try await fetchSolana(for: chain, wallet: wallet, network: network)
        case let .iroha(network):
            return try await fetchIroha(for: chain, wallet: wallet, network: network)
        case .substrate:
            guard let accountId = wallet.fetch(for: chain.accountRequest())?.accountId else {
                return emptyAccountInfos(for: chain)
            }
            return try await fetchSubstrate(for: chain, accountId: accountId)
        }
    }

    func fetchAccountInfo(
        for chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) async throws -> AccountInfo? {
        switch chainKind(for: chainAsset.chain) {
        case .ethereum:
            guard let ethereumRemoteBalanceFetching,
                  let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
                return nil
            }
            let response = try await ethereumRemoteBalanceFetching.fetch(for: chainAsset, accountId: accountId)
            return response.1
        case .ton:
            guard let tonRemoteBalanceFetching else {
                throw ConvenienceError(error: "TON remote fetching unavailable")
            }
            return try await tonRemoteBalanceFetching.fetchAccountInfo(for: chainAsset, wallet: wallet)
        case let .bitcoin(network):
            let map = try await fetchBitcoin(for: chainAsset.chain, wallet: wallet, network: network)
            return map[chainAsset.chainAssetId] ?? nil
        case let .solana(network):
            let map = try await fetchSolana(for: chainAsset.chain, wallet: wallet, network: network)
            return map[chainAsset.chainAssetId] ?? nil
        case let .iroha(network):
            let map = try await fetchIroha(for: chainAsset.chain, wallet: wallet, network: network)
            return map[chainAsset.chainAssetId] ?? nil
        case .substrate:
            guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
                return nil
            }
            let request = createSubstrateRequest(for: chainAsset, accountId: accountId)
            let response = try await storagePerformer.perform([request], chain: chainAsset.chain)
            let map = try createSubstrateMap(from: response, chain: chainAsset.chain)
            let accountInfo = map[chainAsset.chainAssetId] ?? nil
            return accountInfo
        }
    }

    private func chainKind(for chain: ChainModel) -> ChainKind {
        if chain.isTonCompatibilityChain {
            return .ton
        }

        if let network = bitcoinNetwork(for: chain) {
            return .bitcoin(network)
        }

        if let network = solanaNetwork(for: chain) {
            return .solana(network)
        }

        if let network = irohaNetwork(for: chain) {
            return .iroha(network)
        }

        if chain.chainBaseType == .ethereum {
            return .ethereum
        }

        return .substrate
    }

    private func bitcoinNetwork(for chain: ChainModel) -> UniversalWalletRegistry.BitcoinNetwork? {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.bitcoinMainnet.chainId, UniversalWalletRegistry.bitcoinMainnet.id:
            return UniversalWalletRegistry.bitcoinMainnet
        case UniversalWalletRegistry.bitcoinTestnet.chainId, UniversalWalletRegistry.bitcoinTestnet.id:
            return UniversalWalletRegistry.bitcoinTestnet
        default:
            return nil
        }
    }

    private func solanaNetwork(for chain: ChainModel) -> UniversalWalletRegistry.SolanaNetwork? {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.solanaMainnet.chainId, UniversalWalletRegistry.solanaMainnet.id:
            return UniversalWalletRegistry.solanaMainnet
        case UniversalWalletRegistry.solanaDevnet.chainId, UniversalWalletRegistry.solanaDevnet.id:
            return UniversalWalletRegistry.solanaDevnet
        default:
            return nil
        }
    }

    private func irohaNetwork(for chain: ChainModel) -> UniversalWalletRegistry.IrohaNetwork? {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.taira.id:
            return UniversalWalletRegistry.taira
        case UniversalWalletRegistry.nexus.chainId, UniversalWalletRegistry.nexus.id:
            return UniversalWalletRegistry.nexus
        default:
            return nil
        }
    }

    private func emptyAccountInfos(for chain: ChainModel) -> [ChainAssetId: AccountInfo?] {
        Dictionary(uniqueKeysWithValues: chain.chainAssets.map { ($0.chainAssetId, AccountInfo?.none) })
    }

    // MARK: - Private substrate methods

    // MARK: - Private solana methods

    // MARK: - Private Iroha methods
}

// MARK: - Substrate, Ethereum and Bitcoin balances

extension AccountInfoRemoteServiceDefault {
    private func fetchSubstrate(
        for chain: ChainModel,
        accountId: AccountId
    ) async throws -> [ChainAssetId: AccountInfo?] {
        let requests = chain.chainAssets.map { createSubstrateRequest(for: $0, accountId: accountId) }
        let result = try await storagePerformer.perform(requests, chain: chain)
        let map = try createSubstrateMap(from: result, chain: chain)
        return map
    }

    private func createSubstrateMap(
        from result: [MixStorageResponse],
        chain: ChainModel
    ) throws -> [ChainAssetId: AccountInfo?] {
        try result.reduce([ChainAssetId: AccountInfo?]()) { part, response in
            var partial = part
            let components = response.request.requestId.split(separator: ":", maxSplits: 1).map(String.init)
            guard components.count == 2 else { return partial }
            let id = ChainAssetId(chainId: components[0], assetId: components[1])

            let accountInfo = try mapAccountInfo(response: response, chain: chain)
            partial[id] = accountInfo

            return partial
        }
    }

    private func mapAccountInfo(response: MixStorageResponse, chain: ChainModel) throws -> AccountInfo? {
        guard let json = response.json else {
            return nil
        }

        guard let registry = AccountInfoStorageResponseValueRegistry(rawValue: response.request.responseTypeRegistry) else {
            throw ConvenienceError(error: "Response type not register")
        }

        var accountInfo: AccountInfo?
        switch registry {
        case .accountInfo:
            accountInfo = try json.map(to: AccountInfo.self)
        case .orml:
            let ormlAccountInfo = try json.map(to: OrmlAccountInfo.self)
            accountInfo = AccountInfo(ormlAccountInfo: ormlAccountInfo)
        case .equilibrium:
            let eqAccountInfo = try json.map(to: EquilibriumAccountInfo.self)
            let map = eqAccountInfo.data.info?.mapBalances()
            let comps = response.request.requestId.split(separator: ":", maxSplits: 1).map(String.init)
            guard comps.count == 2 else { return nil }
            let chainAssetId = ChainAssetId(chainId: comps[0], assetId: comps[1])
            guard let chainAsset = chain.chainAssets.first(where: { $0.chainAssetId == chainAssetId }) else {
                return nil
            }
            guard let currencyId = chainAsset.asset.currencyId else {
                return nil
            }

            let balance = map?[currencyId]
            accountInfo = AccountInfo(equilibriumFree: balance)
        case .asset:
            let assetAccountInfo = try json.map(to: AssetAccount.self)
            accountInfo = AccountInfo(assetAccount: assetAccountInfo)
        }

        return accountInfo
    }

    private func createSubstrateRequest(for chainAsset: ChainAsset, accountId: AccountId) -> any MixStorageRequest {
        if chainAsset.chain.isEquilibrium || chainAsset.chain.knownChainEquivalent == .genshiro {
            let request = EquilibriumAccountInfotorageRequest(
                parametersType: .encodable(param: accountId),
                storagePath: chainAsset.storagePath,
                requestId: chainAsset.chainAssetId.id
            )
            return request
        }
        switch chainAsset.currencyId {
        case .soraAsset:
            if chainAsset.isUtility {
                let request = AccountInfoStorageRequest(
                    parametersType: .encodable(param: accountId),
                    storagePath: chainAsset.storagePath,
                    requestId: chainAsset.chainAssetId.id
                )
                return request
            } else {
                let params: [[any SSFStorageQueryKit.NMapKeyParamProtocol]] = [
                    [NMapKeyParam(value: accountId)],
                    [NMapKeyParam(value: chainAsset.currencyId)]
                ]
                let request = OrmlAccountInfoStorageRequest(
                    parametersType: .nMap(params: params),
                    storagePath: chainAsset.storagePath,
                    requestId: chainAsset.chainAssetId.id
                )
                return request
            }
        case .equilibrium:
            let request = EquilibriumAccountInfotorageRequest(
                parametersType: .encodable(param: accountId),
                storagePath: chainAsset.storagePath,
                requestId: chainAsset.chainAssetId.id
            )
            return request
        case .assets:
            let params: [[any SSFStorageQueryKit.NMapKeyParamProtocol]] = [
                [NMapKeyParam(value: chainAsset.currencyId)],
                [NMapKeyParam(value: accountId)]
            ]
            let request = AssetAccountStorageRequest(
                parametersType: .nMap(params: params),
                storagePath: chainAsset.storagePath,
                requestId: chainAsset.chainAssetId.id
            )
            return request
        case .none:
            let parametersType: MixStorageRequestParametersType
            if chainAsset.chain.chainId == Chain.reef.genesisHash || chainAsset.chain.chainId == Chain.scuba.genesisHash {
                parametersType = .encodable(param: accountId.toHexString())
            } else {
                parametersType = .encodable(param: accountId)
            }
            let request = AccountInfoStorageRequest(
                parametersType: parametersType,
                storagePath: chainAsset.storagePath,
                requestId: chainAsset.chainAssetId.id
            )
            return request
        default:
            let params: [[any SSFStorageQueryKit.NMapKeyParamProtocol]] = [
                [NMapKeyParam(value: accountId)],
                [NMapKeyParam(value: chainAsset.currencyId)]
            ]
            let request = OrmlAccountInfoStorageRequest(
                parametersType: .nMap(params: params),
                storagePath: chainAsset.storagePath,
                requestId: chainAsset.chainAssetId.id
            )
            return request
        }
    }

    // MARK: - Private ethereum methods

    private func fetchEthereum(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        guard let ethereumRemoteBalanceFetching else {
            throw ConvenienceError(error: "Ethereum remote fetching unavailable")
        }
        let chainAsset = chain.chainAssets
        let response = try await ethereumRemoteBalanceFetching.fetch(for: chainAsset, wallet: wallet)
        let mapped = response.map {
            ($0.key.chainAssetId, $0.value)
        }
        let map = Dictionary(uniqueKeysWithValues: mapped)
        return map
    }

    // MARK: - Private bitcoin methods

    private func fetchBitcoin(
        for chain: ChainModel,
        wallet: MetaAccountModel,
        network: UniversalWalletRegistry.BitcoinNetwork
    ) async throws -> [ChainAssetId: AccountInfo?] {
        var accountInfos = emptyAccountInfos(for: chain)

        guard let bitcoinBalanceSync else {
            throw ConvenienceError(error: "Bitcoin discovery is unavailable")
        }
        guard let mnemonic = try bitcoinMnemonicProvider.mnemonic(for: wallet, chain: chain) else {
            guard let address = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) else {
                throw ConvenienceError(error: "Bitcoin account address is unavailable")
            }
            let result = try await bitcoinBalanceSync.balance(
                address: address,
                network: bitcoinKeyDerivationNetwork(for: network),
                baseURL: bitcoinBalanceBaseURL(for: network)
            )
            NetworkScanStateStore.markSuccess(
                for: chain,
                coverage: .limited,
                walletId: wallet.metaId
            )

            chain.chainAssets.forEach { chainAsset in
                guard isSupportedNativeBitcoinAsset(chainAsset.asset, network: network),
                      result.totalSats >= 0 else {
                    return
                }
                accountInfos[chainAsset.chainAssetId] = AccountInfo(
                    ethBalance: BigUInt(UInt64(result.totalSats))
                )
            }
            RemoteLastKnownBalanceStore.save(
                accountInfos,
                chain: chain,
                walletId: wallet.metaId
            )
            return accountInfos
        }

        do {
            let keyNetwork = bitcoinKeyDerivationNetwork(for: network)
            let indexerNetwork: BitcoinIndexerNetwork = keyNetwork == .mainnet
                ? .mainnet
                : .testnet
            let baseURL = bitcoinBalanceBaseURL(for: network)
            let cacheKey = BitcoinWalletBalanceCache.Key(
                walletId: wallet.metaId,
                network: indexerNetwork,
                baseURL: baseURL,
                gapLimit: network.defaultGapLimit,
                maxLookahead: BitcoinReceiveDiscovery.defaultMaxLookahead
            )
            let result = try await BitcoinWalletBalanceCache.shared.value(
                for: cacheKey
            ) {
                try await bitcoinBalanceSync.balance(
                    mnemonic: mnemonic,
                    passphrase: "",
                    network: keyNetwork,
                    baseURL: baseURL,
                    gapLimit: network.defaultGapLimit,
                    maxLookahead: BitcoinReceiveDiscovery.defaultMaxLookahead
                )
            }
            NetworkScanStateStore.markSuccess(
                for: chain,
                coverage: .complete,
                walletId: wallet.metaId
            )

            chain.chainAssets.forEach { chainAsset in
                accountInfos[chainAsset.chainAssetId] = bitcoinAccountInfo(
                    for: chainAsset,
                    network: network,
                    balanceResult: result
                )
            }
            RemoteLastKnownBalanceStore.save(
                accountInfos,
                chain: chain,
                walletId: wallet.metaId
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw error
        }

        return accountInfos
    }

    private func bitcoinKeyDerivationNetwork(
        for network: UniversalWalletRegistry.BitcoinNetwork
    ) -> BitcoinKeyDerivation.Network {
        network == UniversalWalletRegistry.bitcoinTestnet ? .testnet : .mainnet
    }

    private func bitcoinBalanceBaseURL(
        for network: UniversalWalletRegistry.BitcoinNetwork
    ) -> String {
        let indexerNetwork: BitcoinIndexerNetwork = network == UniversalWalletRegistry.bitcoinTestnet
            ? .testnet
            : .mainnet
        return indexerNetwork.defaultBaseURL.absoluteString
    }

    private func bitcoinAccountInfo(
        for chainAsset: ChainAsset,
        network: UniversalWalletRegistry.BitcoinNetwork,
        balanceResult: BitcoinBalanceSyncResult
    ) -> AccountInfo? {
        guard
            isSupportedNativeBitcoinAsset(chainAsset.asset, network: network),
            balanceResult.totalSats >= 0
        else {
            return nil
        }

        return AccountInfo(ethBalance: BigUInt(UInt64(balanceResult.totalSats)))
    }

    private func isSupportedNativeBitcoinAsset(
        _ asset: AssetModel,
        network: UniversalWalletRegistry.BitcoinNetwork
    ) -> Bool {
        asset.id.uppercased() == network.nativeAsset.id &&
            asset.symbol.uppercased() == network.nativeAsset.symbol &&
            asset.precision == UInt16(network.nativeAsset.decimals) &&
            asset.isNative
    }
}

// MARK: - Solana balances and discovery

extension AccountInfoRemoteServiceDefault {
    private func fetchSolana(
        for chain: ChainModel,
        wallet: MetaAccountModel,
        network: UniversalWalletRegistry.SolanaNetwork
    ) async throws -> [ChainAssetId: AccountInfo?] {
        var accountInfos = emptyAccountInfos(for: chain)

        guard
            network == UniversalWalletRegistry.solanaMainnet,
            let solanaBalanceSync,
            let address = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        else {
            return accountInfos
        }

        do {
            let result = try await solanaBalanceSync.balances(
                wallet: address,
                network: network,
                baseURL: solanaBalanceBaseURL(for: chain),
                includeTokenMetadata: true
            )

            let discoveredAssets = discoveredSolanaAssets(from: result, chain: chain)
            await dynamicAssetCatalogInjector?.inject(assetModels: discoveredAssets, into: chain)
            let effectiveChainAssets = chain.chainAssets + discoveredAssets.map {
                ChainAsset(chain: chain, asset: $0)
            }

            effectiveChainAssets.forEach { chainAsset in
                accountInfos[chainAsset.chainAssetId] = solanaAccountInfo(
                    for: chainAsset,
                    network: network,
                    balanceResult: result
                )
            }
            RemoteLastKnownBalanceStore.save(
                accountInfos,
                chain: chain,
                walletId: wallet.metaId
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw error
        }

        return accountInfos
    }

    private func discoveredSolanaAssets(
        from result: SolanaBalanceSyncResult,
        chain: ChainModel
    ) -> [AssetModel] {
        let registryIds = Set(chain.assets.map(\.id))
        let groupedBalances = Dictionary(grouping: result.tokenBalances) {
            $0.contractAddress ?? $0.assetId
        }

        return groupedBalances.compactMap { mint, balances in
            guard !mint.isEmpty,
                  !registryIds.contains(mint),
                  Set(balances.map(\.decimals)).count == 1,
                  let decimals = balances.first?.decimals,
                  let precision = UInt16(exactly: decimals) else {
                return nil
            }

            var total = BigUInt.zero
            for balance in balances {
                guard let amount = BigUInt(balance.amount) else {
                    return nil
                }
                total += amount
            }
            guard total > .zero else {
                return nil
            }

            let shortMint = IrohaAccountInfoMapping.shortenedAssetIdentifier(mint)
            let symbol = balances.compactMap { IrohaAccountInfoMapping.sanitizedAssetText($0.symbol) }.first ?? shortMint
            let name = balances.compactMap { IrohaAccountInfoMapping.sanitizedAssetText($0.name) }.first ?? symbol
            let asset = AssetModel(
                id: mint,
                name: name,
                symbol: symbol,
                precision: precision,
                icon: nil,
                price: nil,
                fiatDayChange: nil,
                currencyId: mint,
                existentialDeposit: nil,
                color: nil,
                isUtility: false,
                isNative: false,
                staking: nil,
                purchaseProviders: nil,
                type: nil,
                ethereumType: nil,
                priceProvider: nil,
                coingeckoPriceId: nil
            )
            AssetTrustResolver.markUnverified(ChainAsset(chain: chain, asset: asset))
            return asset
        }
    }

    private func solanaBalanceBaseURL(for chain: ChainModel) -> String? {
        chain.externalApi?.history?.url.absoluteString
    }

    private func solanaAccountInfo(
        for chainAsset: ChainAsset,
        network: UniversalWalletRegistry.SolanaNetwork,
        balanceResult: SolanaBalanceSyncResult
    ) -> AccountInfo? {
        if isSupportedNativeSolanaAsset(chainAsset.asset, network: network) {
            guard balanceResult.nativeBalance.decimals == Int(chainAsset.asset.precision),
                  let amount = BigUInt(balanceResult.nativeBalance.amount) else {
                return nil
            }

            return AccountInfo(ethBalance: amount)
        }

        let balances = balanceResult.tokenBalances.filter {
            $0.assetId == chainAsset.asset.id || $0.contractAddress == chainAsset.asset.id
        }
        guard balances.isNotEmpty else {
            return AccountInfo(ethBalance: .zero)
        }
        guard Set(balances.map(\.decimals)).count == 1,
              balances.first?.decimals == Int(chainAsset.asset.precision) else {
            return nil
        }

        var total = BigUInt.zero
        for balance in balances {
            guard let amount = BigUInt(balance.amount) else {
                return nil
            }
            total += amount
        }

        return AccountInfo(ethBalance: total)
    }

    private func isSupportedNativeSolanaAsset(
        _ asset: AssetModel,
        network: UniversalWalletRegistry.SolanaNetwork
    ) -> Bool {
        asset.id.uppercased() == network.nativeAsset.id &&
            asset.symbol.uppercased() == network.nativeAsset.symbol &&
            asset.precision == UInt16(network.nativeAsset.decimals) &&
            asset.isNative
    }
}

// MARK: - Iroha balances and pagination

extension AccountInfoRemoteServiceDefault {
    private func fetchIroha(
        for chain: ChainModel,
        wallet: MetaAccountModel,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> [ChainAssetId: AccountInfo?] {
        var accountInfos = emptyAccountInfos(for: chain)

        guard let irohaToriiClient else {
            throw ConvenienceError(error: "Iroha remote fetching unavailable")
        }
        guard let address = UniversalWalletAccountAddressResolver.address(
            for: chain,
            wallet: wallet
        ) else {
            throw ConvenienceError(error: "Iroha account address is unavailable")
        }

        do {
            let baseURL = IrohaAccountInfoMapping.irohaBalanceBaseURL(for: chain, network: network)
            let validatesCanonicalTairaXor = IrohaAccountInfoMapping.shouldValidateCanonicalTairaXor(network: network)
            let tairaXorAliasResolution: IrohaAssetAliasResolution?
            let tairaXorDefinition: IrohaAssetDefinitionListItem?
            if validatesCanonicalTairaXor {
                tairaXorAliasResolution = try await irohaToriiClient.resolveAssetAlias(
                    UniversalWalletRegistry.tairaNativeXorAlias,
                    baseURL: baseURL
                )
                tairaXorDefinition = try await irohaToriiClient.assetDefinition(
                    selector: UniversalWalletRegistry.tairaNativeXorAlias,
                    baseURL: baseURL
                )
            } else {
                tairaXorAliasResolution = nil
                tairaXorDefinition = nil
            }
            var items = try await fetchIrohaAssets(
                address: address, baseURL: baseURL, client: irohaToriiClient, network: network
            )

            // Ignore rows for other accounts consistently, including discovery.
            items = items.filter { IrohaAccountInfoMapping.irohaAccountAsset($0, matchesAddress: address) }
            let registryIds = Set(chain.assets.map(\.id))
            let requiredDefinitionIds = Set(items.compactMap { item -> String? in
                let assetId = IrohaAccountInfoMapping.sanitizedAssetText(item.assetID) ?? item.asset
                guard !registryIds.contains(assetId) else {
                    return nil
                }
                return assetId
            })
            let definitionsResult = try await fetchIrohaDefinitions(
                requiredAssetIds: requiredDefinitionIds,
                baseURL: baseURL,
                client: irohaToriiClient
            )
            let definitions = [tairaXorDefinition].compactMap { $0 } + definitionsResult.items.filter {
                $0.id != tairaXorDefinition?.id
            }
            if let tairaXorAliasResolution, let tairaXorDefinition {
                try IrohaAccountInfoMapping.validateCanonicalTairaXor(
                    chain: chain,
                    aliasResolution: tairaXorAliasResolution,
                    definition: tairaXorDefinition
                )
            }
            let discoveries = try IrohaAccountInfoMapping.discoveredIrohaAssets(
                from: items,
                definitions: definitions,
                chain: chain
            )
            let discoveredAssets = discoveries.map(\.asset)
            let effectiveChainAssets = chain.chainAssets + discoveredAssets.map {
                ChainAsset(chain: chain, asset: $0)
            }

            for chainAsset in effectiveChainAssets {
                accountInfos[chainAsset.chainAssetId] = try IrohaAccountInfoMapping.irohaAccountInfo(
                    for: chainAsset,
                    address: address,
                    items: items
                )
            }
            // A response is atomic: never publish discovery metadata or replace
            // last-known balances until every applicable quantity is valid.
            for discovery in discoveries {
                let chainAsset = ChainAsset(chain: chain, asset: discovery.asset)
                DynamicAssetPrecisionStore.remember(discovery.asset.precision, for: chainAsset.assetKey)
                if discovery.isMetadataMissing {
                    AssetTrustResolver.markMissing(chainAsset)
                } else {
                    AssetTrustResolver.markUnverified(chainAsset)
                }
            }
            await dynamicAssetCatalogInjector?.inject(assetModels: discoveredAssets, into: chain)
            RemoteLastKnownBalanceStore.save(
                accountInfos,
                chain: chain,
                walletId: wallet.metaId
            )
            NetworkScanStateStore.markSuccess(
                for: chain,
                coverage: definitionsResult.isComplete ? .complete : .limited,
                walletId: wallet.metaId
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw error
        }

        return accountInfos
    }

    private func fetchIrohaAssets(
        address: String, baseURL: String?, client: IrohaToriiClientProtocol,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> [IrohaAccountAssetListItem] {
        var items: [IrohaAccountAssetListItem] = []
        var offset: Int64 = 0
        var hasMore = true
        var pageCount = 0
        var seenPageFingerprints = Set<String>()

        while hasMore {
            guard pageCount < 1000 else {
                throw ConvenienceError(error: "Iroha account-asset pagination exceeded its safety bound")
            }
            let response = try await client.accountAssets(
                accountID: address,
                baseURL: baseURL,
                limit: IrohaToriiRoutes.maxLimit,
                offset: offset,
                countMode: nil,
                asset: nil,
                scope: nil,
                network: network
            )
            let responseHasMore = try irohaResponseHasMore(
                explicit: response.hasMore,
                offset: offset,
                itemCount: response.items.count,
                pageLimit: IrohaToriiRoutes.maxLimit
            )
            let fingerprint = response.items.map {
                [$0.accountID, $0.assetID, $0.asset, $0.quantity, $0.scope]
                    .compactMap { $0 }
                    .joined(separator: "|")
            }.joined(separator: "\n")
            guard !responseHasMore || seenPageFingerprints.insert(fingerprint).inserted else {
                throw ConvenienceError(error: "Iroha account-asset pagination repeated a page")
            }
            items.append(contentsOf: response.items)
            hasMore = responseHasMore && !response.items.isEmpty
            let pageSize = Int64(response.items.count)
            guard offset <= Int64.max - pageSize else {
                throw ConvenienceError(error: "Iroha account-asset pagination offset overflow")
            }
            offset += pageSize
            pageCount += 1
        }

        return items
    }

    private func fetchIrohaDefinitions(
        requiredAssetIds: Set<String>,
        baseURL: String?,
        client: IrohaToriiClientProtocol
    ) async throws -> (items: [IrohaAssetDefinitionListItem], isComplete: Bool) {
        guard requiredAssetIds.isNotEmpty else {
            return ([], true)
        }

        var definitions: [IrohaAssetDefinitionListItem] = []
        var foundIds = Set<String>()
        var seenPageFingerprints = Set<String>()
        var offset: Int64 = 0

        for _ in 0 ..< 1000 {
            let response = try await client.assetDefinitions(
                baseURL: baseURL,
                limit: IrohaToriiRoutes.maxLimit,
                offset: offset,
                countMode: nil
            )
            let responseHasMore = try irohaResponseHasMore(
                explicit: response.hasMore,
                offset: offset,
                itemCount: response.items.count,
                pageLimit: IrohaToriiRoutes.maxLimit
            )
            let pageIds = response.items.map(\.id)
            let fingerprint = pageIds.joined(separator: "\n")
            guard !responseHasMore || seenPageFingerprints.insert(fingerprint).inserted else {
                throw ConvenienceError(error: "Iroha asset-definition pagination repeated a page")
            }

            definitions.append(contentsOf: response.items)
            foundIds.formUnion(pageIds)
            if requiredAssetIds.isSubset(of: foundIds) {
                return (definitions, true)
            }
            guard responseHasMore, response.items.isNotEmpty else {
                return (definitions, false)
            }

            let pageSize = Int64(response.items.count)
            guard offset <= Int64.max - pageSize else {
                throw ConvenienceError(error: "Iroha asset-definition pagination offset overflow")
            }
            offset += pageSize
        }

        throw ConvenienceError(error: "Iroha asset-definition pagination exceeded its safety bound")
    }

    private func irohaResponseHasMore(
        explicit: Bool?,
        offset: Int64,
        itemCount: Int,
        pageLimit: Int
    ) throws -> Bool {
        if let explicit {
            return explicit
        }

        guard offset >= 0, itemCount >= 0, pageLimit > 0 else {
            throw ConvenienceError(error: "Iroha pagination metadata is invalid")
        }
        guard let itemCount64 = Int64(exactly: itemCount),
              offset <= Int64.max - itemCount64 else {
            throw ConvenienceError(error: "Iroha pagination offset overflow")
        }

        return itemCount >= pageLimit
    }
}

extension AccountInfoRemoteServiceDefault: AccountInfoLastKnownBalanceProviding {
    func lastKnownAccountInfos(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) -> [ChainAssetId: AccountInfo?] {
        RemoteLastKnownBalanceStore.load(chain: chain, walletId: wallet.metaId)
    }
}
