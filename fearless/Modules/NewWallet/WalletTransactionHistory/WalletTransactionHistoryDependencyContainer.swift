import RobinHood

import SSFModels
import SoraFoundation

enum WalletTransactionHistoryDependencyContainerError: Error {
    case unsupported
}

protocol WalletTransactionHistoryDependencyContaining: AnyObject {
    var dependencies: WalletTransactionHistoryDependencyContainer.WalletTransactionHistoryDependencies? { get set }
    func createDependencies(for chainAsset: ChainAsset, selectedAccount: MetaAccountModel) throws
}

final class WalletTransactionHistoryDependencyContainer: WalletTransactionHistoryDependencyContaining {
    struct WalletTransactionHistoryDependencies {
        let dataProvider: SingleValueProvider<AssetTransactionPageData>?
        let historyService: HistoryServiceProtocol
    }

    private let selectedAccount: MetaAccountModel
    var dependencies: WalletTransactionHistoryDependencies?

    init(selectedAccount: MetaAccountModel) {
        self.selectedAccount = selectedAccount
    }

    func createDependencies(for chainAsset: ChainAsset, selectedAccount: MetaAccountModel) throws {
        let txStorage: CoreDataRepository<TransactionHistoryItem, CDTransactionHistoryItem> =
            SubstrateDataStorageFacade.shared.createRepository()

        guard
            let operationFactory = HistoryOperationFactoriesAssembly.createOperationFactory(
                chain: chainAsset.chain,
                txStorage: AnyDataProviderRepository(txStorage),
                wallet: selectedAccount
            )
        else {
            throw WalletTransactionHistoryDependencyContainerError.unsupported
        }

        let dataProviderFactory = HistoryDataProviderFactory(
            operationFactory: operationFactory
        )

        let service = HistoryService(operationFactory: operationFactory, operationQueue: OperationQueue())
        var dataProvider: SingleValueProvider<AssetTransactionPageData>?
        let filters = transactionHistoryFilters(for: chainAsset.chain).compactMap {
            $0.items as? [WalletTransactionHistoryFilter]
        }.reduce([], +)

        if let address = UniversalWalletAccountAddressResolver.address(for: chainAsset.chain, wallet: selectedAccount) {
            let cacheId = (operationFactory as? BitcoinHistoryOperationFactory)?.cacheIdentifier ?? address
            dataProvider = try? dataProviderFactory.createDataProvider(
                for: address,
                asset: chainAsset.asset,
                chain: chainAsset.chain,
                targetIdentifier: "wallet.transaction.history.\(cacheId).\(chainAsset.chainAssetId)",
                filters: filters
            )
        }
        dependencies = WalletTransactionHistoryDependencies(dataProvider: dataProvider, historyService: service)
    }

    private func getUtilityAsset(for chainAsset: ChainAsset?) -> ChainAsset? {
        guard let chainAsset = chainAsset else { return nil }
        if chainAsset.chain.isSora, !chainAsset.isUtility,
           let utilityAsset = chainAsset.chain.utilityChainAssets().first {
            return utilityAsset
        }
        return chainAsset
    }

    func transactionHistoryFilters(for chain: ChainModel) -> [FilterSet] {
        var filters: [WalletTransactionHistoryFilter] = [
            WalletTransactionHistoryFilter(type: .transfer, selected: true)
        ]
        if chain.externalApi?.history?.type != .giantsquid {
            filters.insert(WalletTransactionHistoryFilter(type: .other, selected: true), at: 1)
        }
        if chain.hasStakingRewardHistory || chain.isSora {
            filters.insert(WalletTransactionHistoryFilter(type: .reward, selected: true), at: 1)
        }
        if chain.hasPolkaswap || chain.isTonCompatibilityChain {
            filters.insert(WalletTransactionHistoryFilter(type: .swap, selected: true), at: 0)
            filters.removeAll(where: { $0.type == .other })
        }

        return [FilterSet(
            title: R.string.localizable.commonShow(
                preferredLanguages: LocalizationManager.shared.selectedLocale.rLanguages
            ),
            items: filters
        )]
    }
}
