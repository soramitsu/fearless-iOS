import Foundation
import SoraKeystore
import RobinHood
import SSFModels

final class StakingAssetSettings: PersistentValueSettings<ChainAsset> {
    /// What setup resolves: the asset to use now and, when the stored choice should change, its replacement.
    struct Resolution {
        let chainAsset: ChainAsset
        /// Nil keeps the stored choice as it is.
        let replacement: ChainAssetId?
    }

    /// Every instance stores the same preference. Writes are serialized so a setup can replace the stored
    /// choice only while it is still the one that setup started from.
    private static let storedChoiceLock = NSLock()

    let settings: SettingsManagerProtocol
    let operationQueue: OperationQueue
    let wallet: MetaAccountModel

    private let setupGenerationLock = NSLock()
    private var setupGeneration = UUID()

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

    /// An explicit save outdates any setup still resolving on this instance.
    override func prepareForSaveInvocation() {
        _ = replaceSetupGeneration()
    }

    override func setup(
        runningCompletionIn queue: DispatchQueue?,
        completionClosure: ((Result<ChainAsset?, Error>) -> Void)?
    ) {
        let generation = replaceSetupGeneration()

        performAfterPendingSaves {
            let stored = self.settings.stakingAsset

            self.resolve(stored: stored) { result in
                self.commitIfCurrent(result, stored: stored, generation: generation)

                if let completionClosure {
                    dispatchInQueueWhenPossible(queue) {
                        completionClosure(result.map { $0?.chainAsset })
                    }
                }
            }
        }
    }

    override func performSetup(completionClosure: @escaping (Result<ChainAsset?, Error>) -> Void) {
        resolve(stored: settings.stakingAsset) { result in
            completionClosure(result.map { $0?.chainAsset })
        }
    }

    /// The saved asset while its network is enabled and the wallet has an account there; otherwise the
    /// first enabled network with a staking asset and an account. A disabled network is never returned.
    /// A fallback is stored only when the saved choice is missing or unusable for good. One on a disabled
    /// network (withdrawn by the catalog, or without a usable node right now) stays stored, so the user's
    /// choice returns with its network.
    static func resolve(
        saved: ChainAssetId?,
        chains: [ChainModel],
        hasAccount: (ChainModel) -> Bool
    ) -> Resolution? {
        let enabledChains = chains.filter { !$0.disabled }

        if
            let saved,
            let selectedChain = enabledChains.first(where: { $0.chainId == saved.chainId }),
            let selectedAsset = selectedChain.assets.first(where: { $0.id == saved.assetId }),
            hasAccount(selectedChain) {
            return Resolution(chainAsset: ChainAsset(chain: selectedChain, asset: selectedAsset), replacement: nil)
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

        let savedNetworkIsDisabled = saved.map { saved in
            chains.contains { $0.chainId == saved.chainId && $0.disabled }
        } ?? false

        return Resolution(
            chainAsset: ChainAsset(chain: chain, asset: asset),
            replacement: savedNetworkIsDisabled ? nil : ChainAssetId(chainId: chain.chainId, assetId: asset.id)
        )
    }

    override func performSave(
        value: ChainAsset,
        completionClosure: @escaping (Result<ChainAsset, Error>) -> Void
    ) {
        Self.storedChoiceLock.lock()
        settings.stakingAsset = ChainAssetId(
            chainId: value.chain.chainId,
            assetId: value.asset.id
        )
        Self.storedChoiceLock.unlock()

        completionClosure(.success(value))
    }

    private func resolve(
        stored: ChainAssetId?,
        completion: @escaping (Result<Resolution?, Error>) -> Void
    ) {
        let filter: NSPredicate

        if let chainAssetId = stored {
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

        let wallet = self.wallet
        let mappingOperation = ClosureOperation<Resolution?> {
            let chains = try fetchOperation.extractNoCancellableResultData()

            return Self.resolve(
                saved: stored,
                chains: chains,
                hasAccount: { wallet.fetch(for: $0.accountRequest()) != nil }
            )
        }

        mappingOperation.addDependency(fetchOperation)

        mappingOperation.completionBlock = {
            do {
                let result = try mappingOperation.extractNoCancellableResultData()
                completion(.success(result))
            } catch {
                completion(.failure(error))
            }
        }

        operationQueue.addOperations([fetchOperation, mappingOperation], waitUntilFinished: false)
    }

    private func replaceSetupGeneration() -> UUID {
        let generation = UUID()

        setupGenerationLock.lock()
        setupGeneration = generation
        setupGenerationLock.unlock()

        return generation
    }

    /// Publishes a setup result only if no save on this instance came after the setup began, and stores
    /// its replacement only if no instance changed the stored choice meanwhile.
    private func commitIfCurrent(
        _ result: Result<Resolution?, Error>,
        stored: ChainAssetId?,
        generation: UUID
    ) {
        applySetupResultAtomically(result.map { $0?.chainAsset }) { applyValue in
            self.setupGenerationLock.lock()
            defer { self.setupGenerationLock.unlock() }

            guard self.setupGeneration == generation else {
                return false
            }

            if case let .success(resolution) = result, let replacement = resolution?.replacement {
                Self.storedChoiceLock.lock()
                if self.settings.stakingAsset == stored {
                    self.settings.stakingAsset = replacement
                }
                Self.storedChoiceLock.unlock()
            }

            applyValue()

            return true
        }
    }
}
