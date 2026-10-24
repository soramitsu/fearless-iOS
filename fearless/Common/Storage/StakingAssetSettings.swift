import Foundation
import SoraKeystore
import RobinHood
import SSFModels

final class StakingAssetSettings: PersistentValueSettings<ChainAsset> {
    let settings: SettingsManagerProtocol
    let operationQueue: OperationQueue
    let wallet: MetaAccountModel

    init(
        storageFacade: StorageFacadeProtocol,
        settings: SettingsManagerProtocol,
        operationQueue: OperationQueue,
        wallet: MetaAccountModel
    ) {
        self.settings = settings
        self.operationQueue = operationQueue
        self.wallet = wallet

        super.init(storageFacade: storageFacade)
    }

    override func performSetup(completionClosure: @escaping (Result<ChainAsset?, Error>) -> Void) {
        let filter: NSPredicate
        let maybeChainAssetId = settings.stakingAsset

        if let chainAssetId = maybeChainAssetId {
            filter = NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate.chainBy(identifier: chainAssetId.chainId),
                NSPredicate.relayChains()
            ])
        } else {
            filter = NSPredicate.relayChains()
        }

        let factory = ChainRepositoryFactory(storageFacade: storageFacade)
        let repository = AnyDataProviderRepository(factory.createRepository(for: filter))

        let fetchOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())

        let mappingOperation = ClosureOperation<ChainAsset?> { [weak self] in
            let chains = try fetchOperation.extractNoCancellableResultData()

            guard
                let self,
                let resolution = Self.resolve(
                    saved: maybeChainAssetId,
                    chains: chains,
                    hasAccount: { self.wallet.fetch(for: $0.accountRequest()) != nil }
                )
            else {
                return nil
            }

            if !resolution.isSaved {
                self.settings.stakingAsset = ChainAssetId(
                    chainId: resolution.chainAsset.chain.chainId,
                    assetId: resolution.chainAsset.asset.id
                )
            }

            return resolution.chainAsset
        }

        mappingOperation.addDependency(fetchOperation)

        mappingOperation.completionBlock = {
            do {
                let result = try mappingOperation.extractNoCancellableResultData()
                completionClosure(.success(result))
            } catch {
                completionClosure(.failure(error))
            }
        }

        operationQueue.addOperations([fetchOperation, mappingOperation], waitUntilFinished: false)
    }

    /// The saved asset while its network is enabled and the wallet has an account there; otherwise the
    /// first enabled network with a staking asset and an account. A disabled network (one the chain
    /// catalog withdrew, such as a network with no live nodes) is never returned.
    static func resolve(
        saved: ChainAssetId?,
        chains: [ChainModel],
        hasAccount: (ChainModel) -> Bool
    ) -> (chainAsset: ChainAsset, isSaved: Bool)? {
        let enabledChains = chains.filter { !$0.disabled }

        if
            let saved,
            let selectedChain = enabledChains.first(where: { $0.chainId == saved.chainId }),
            let selectedAsset = selectedChain.assets.first(where: { $0.id == saved.assetId }),
            hasAccount(selectedChain) {
            return (ChainAsset(chain: selectedChain, asset: selectedAsset), true)
        }

        let maybeChain = enabledChains.first { chain in
            chain.assets.contains(where: { $0.staking != nil }) && hasAccount(chain)
        }

        guard
            let chain = maybeChain,
            let asset = chain.assets.first(where: { $0.staking != nil })
        else {
            return nil
        }

        return (ChainAsset(chain: chain, asset: asset), false)
    }

    override func performSave(
        value: ChainAsset,
        completionClosure: @escaping (Result<ChainAsset, Error>) -> Void
    ) {
        settings.stakingAsset = ChainAssetId(
            chainId: value.chain.chainId,
            assetId: value.asset.id
        )

        completionClosure(.success(value))
    }
}
