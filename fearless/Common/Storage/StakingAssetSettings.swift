import Foundation
import SoraKeystore
import RobinHood
import SSFModels

final class StakingAssetSettings: PersistentValueSettings<ChainAsset> {
    /// The staking screen the settings resolve an asset for. Both share one stored choice.
    enum Module {
        case staking
        case nominationPools

        func offers(_ chain: ChainModel) -> Bool {
            switch self {
            case .staking:
                return true
            case .nominationPools:
                return chain.options?.contains(.poolStaking) == true
            }
        }
    }

    /// What setup resolves: the asset to use now and, when the stored choice should change, its replacement.
    struct Resolution {
        let chainAsset: ChainAsset
        /// Nil keeps the stored choice as it is.
        let replacement: ChainAssetId?
        /// The asset stands in for a stored choice of this module's kind that cannot be used now, one on a
        /// disabled network. Choosing the asset on screen then replaces that choice.
        var standsInForStoredChoice = false
        /// The networks this resolution found usable: enabled, offering the module, with an account of the wallet.
        var usableChainIds: Set<ChainModel.Id> = []
    }

    /// The asset shown while it stands in for a stored choice of this module's kind that cannot be used now,
    /// and that stored choice, as the setup that published the asset found them.
    struct StandIn: Equatable {
        let shown: ChainAssetId
        let storedChoice: ChainAssetId
    }

    /// What one setup came to. Only `committed` is something to act on: it carries the value these
    /// settings now publish, and `standIn` says what it stands in for.
    enum SetupOutcome {
        /// Nil when no enabled network offers this module's staking to the wallet.
        case committed(ChainAsset?)
        /// A save or a later setup on this instance came after this setup began, and reports instead.
        case superseded
        case failed(Error)
    }

    enum SetupError: Error {
        case superseded
    }

    private enum Commit {
        case finished(SetupOutcome)
        case storedChoiceChanged
    }

    /// Every instance stores the same preference. Its writes, and each setup's compare-and-replace, run in
    /// order on this queue and never under a lock: a defaults write posts UserDefaults.didChangeNotification
    /// synchronously, and an observer on the main queue then waits for a main thread that may itself be
    /// waiting for one of these settings.
    private static let storedChoiceQueue = DispatchQueue(label: "jp.co.soramitsu.fearless.staking.stored-choice")

    let settings: SettingsManagerProtocol
    let operationQueue: OperationQueue
    let wallet: MetaAccountModel
    let module: Module

    private let setupGenerationLock = NSLock()
    private var setupGeneration = UUID()

    private let standInLock = NSLock()
    private var publishedStandIn: StandIn?
    private var publishedUsableChainIds: Set<ChainModel.Id>?

    /// Set together with the value a setup publishes, nil when that value is the stored choice itself or
    /// stands in for nothing, and cleared by a save. The screen built from these settings reads it when a
    /// network is picked, so it knows what its asset stands in for from the first setup on.
    var standIn: StandIn? {
        standInLock.lock()
        defer { standInLock.unlock() }

        return publishedStandIn
    }

    /// The networks the last published setup found usable, nil before one. A screen that a resolution moves to
    /// another network reads it to tell a network it had to leave (withdrawn by the catalog, say) from one
    /// the stored choice merely moved away from.
    var usableChainIds: Set<ChainModel.Id>? {
        standInLock.lock()
        defer { standInLock.unlock() }

        return publishedUsableChainIds
    }

    init(
        storageFacade: StorageFacadeProtocol,
        settings: SettingsManagerProtocol,
        operationQueue: OperationQueue,
        wallet: MetaAccountModel,
        module: Module = .staking
    ) {
        self.settings = settings
        self.operationQueue = operationQueue
        self.wallet = wallet
        self.module = module

        super.init(storageFacade: storageFacade)
    }

    /// An explicit save outdates any setup still resolving on this instance, and what the shown asset stood
    /// in for: the saved asset is the stored choice.
    override func prepareForSaveInvocation() {
        _ = replaceSetupGeneration()
        setStandIn(nil)
    }

    /// Whether picking `choice` changes anything. Another asset than the one shown always does. Picking the
    /// one shown stores it only while it stands in for the choice still stored, one this screen cannot use
    /// now (on a disabled network): the user chose it, so that choice must not come back with its network.
    /// Any other stored choice stays: one the staking screen uses while the pool screen shows another
    /// network, for example, or one another screen stored since this one resolved.
    static func isNewChoice(
        _ choice: ChainAssetId,
        displayed: ChainAssetId?,
        stored: ChainAssetId?,
        standIn: StandIn?
    ) -> Bool {
        guard choice == displayed else {
            return true
        }

        guard let standIn, standIn.shown == choice, standIn.storedChoice == stored else {
            return false
        }

        return choice != stored
    }

    /// Whether the stored choice changed since the shown asset was resolved to stand in for it: the screen
    /// then shows what an earlier choice resolved to, and should resolve again.
    static func isStandInOutdated(_ standIn: StandIn?, stored: ChainAssetId?) -> Bool {
        standIn.map { $0.storedChoice != stored } ?? false
    }

    override func setup(
        runningCompletionIn queue: DispatchQueue?,
        completionClosure: ((Result<ChainAsset?, Error>) -> Void)?
    ) {
        resolveAndCommit(runningCompletionIn: queue) { outcome in
            switch outcome {
            case let .committed(chainAsset):
                completionClosure?(.success(chainAsset))
            case .superseded:
                completionClosure?(.failure(SetupError.superseded))
            case let .failed(error):
                completionClosure?(.failure(error))
            }
        }
    }

    /// Resolves the asset from storage and publishes it, storing a replacement when the stored choice is
    /// unusable for good. `completion` runs once, in `queue`.
    func resolveAndCommit(
        runningCompletionIn queue: DispatchQueue?,
        completion: @escaping (SetupOutcome) -> Void
    ) {
        let generation = replaceSetupGeneration()

        performAfterPendingSaves {
            self.resolveAndCommit(generation: generation) { outcome in
                dispatchInQueueWhenPossible(queue) {
                    completion(outcome)
                }
            }
        }
    }

    override func performSetup(completionClosure: @escaping (Result<ChainAsset?, Error>) -> Void) {
        Self.storedChoiceQueue.async {
            self.resolve(stored: self.settings.stakingAsset) { result in
                completionClosure(result.map { $0?.chainAsset })
            }
        }
    }

    /// The saved asset while its network is enabled, offers the module and has an account of the wallet,
    /// and the asset still stakes; otherwise the first such network with a staking asset, relay chains
    /// before parachains. A disabled network is never returned. A fallback is stored only when the saved
    /// choice is missing or unusable for good: one on a disabled network (withdrawn by the catalog, or
    /// without a usable node right now) stays stored, so the user's choice returns with its network, and
    /// the pool screen never replaces a choice the staking screen may still use.
    static func resolve(
        saved: ChainAssetId?,
        chains: [ChainModel],
        module: Module = .staking,
        hasAccount: (ChainModel) -> Bool
    ) -> Resolution? {
        let usableChains = chains.filter {
            !$0.disabled && module.offers($0) && hasAccount($0) && $0.assets.contains { $0.staking != nil }
        }
        let usableChainIds = Set(usableChains.map(\.chainId))

        if
            let saved,
            let selectedChain = usableChains.first(where: { $0.chainId == saved.chainId }),
            let selectedAsset = selectedChain.assets.first(where: { $0.id == saved.assetId && $0.staking != nil }) {
            return Resolution(
                chainAsset: ChainAsset(chain: selectedChain, asset: selectedAsset),
                replacement: nil,
                usableChainIds: usableChainIds
            )
        }

        let candidates = usableChains.filter(\.isRelaychain) + usableChains.filter { !$0.isRelaychain }

        guard
            let chain = candidates.first(where: { chain in chain.assets.contains { $0.staking != nil } }),
            let asset = chain.assets.first(where: { $0.staking != nil })
        else {
            return nil
        }

        // A stored choice of this module's kind that is only unusable for now: its network is disabled.
        let savedChain = saved.flatMap { saved in chains.first { $0.chainId == saved.chainId } }
        let isStoredChoiceUnusableForNow = savedChain.map { $0.disabled && module.offers($0) } ?? false

        let keepsStoredChoice: Bool
        switch module {
        case .staking:
            keepsStoredChoice = isStoredChoiceUnusableForNow
        case .nominationPools:
            keepsStoredChoice = saved != nil
        }

        return Resolution(
            chainAsset: ChainAsset(chain: chain, asset: asset),
            replacement: keepsStoredChoice ? nil : ChainAssetId(chainId: chain.chainId, assetId: asset.id),
            standsInForStoredChoice: isStoredChoiceUnusableForNow,
            usableChainIds: usableChainIds
        )
    }

    override func performSave(
        value: ChainAsset,
        completionClosure: @escaping (Result<ChainAsset, Error>) -> Void
    ) {
        let choice = ChainAssetId(chainId: value.chain.chainId, assetId: value.asset.id)

        Self.storedChoiceQueue.async {
            self.settings.stakingAsset = choice

            completionClosure(.success(value))
        }
    }

    private func resolveAndCommit(generation: UUID, completion: @escaping (SetupOutcome) -> Void) {
        Self.storedChoiceQueue.async {
            let stored = self.settings.stakingAsset

            self.resolve(stored: stored) { result in
                Self.storedChoiceQueue.async {
                    switch self.commit(result, stored: stored, generation: generation) {
                    case let .finished(outcome):
                        completion(outcome)
                    case .storedChoiceChanged:
                        self.resolveAndCommit(generation: generation, completion: completion)
                    }
                }
            }
        }
    }

    private func resolve(
        stored: ChainAssetId?,
        completion: @escaping (Result<Resolution?, Error>) -> Void
    ) {
        // Every chain: a parachain is the fallback when no relay chain is usable. The order is the picker's.
        let factory = ChainRepositoryFactory(storageFacade: storageFacade)
        let repository = AnyDataProviderRepository(
            factory.createRepository(sortDescriptors: [NSSortDescriptor.chainsByAddressPrefix])
        )

        let fetchOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())

        let wallet = self.wallet
        let module = self.module
        let mappingOperation = ClosureOperation<Resolution?> {
            let chains = try fetchOperation.extractNoCancellableResultData()

            return Self.resolve(
                saved: stored,
                chains: chains,
                module: module,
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

    private func isCurrent(_ generation: UUID) -> Bool {
        setupGenerationLock.lock()
        defer { setupGenerationLock.unlock() }

        return setupGeneration == generation
    }

    private func setStandIn(_ standIn: StandIn?) {
        standInLock.lock()
        publishedStandIn = standIn
        standInLock.unlock()
    }

    private func setUsableChainIds(_ chainIds: Set<ChainModel.Id>) {
        standInLock.lock()
        publishedUsableChainIds = chainIds
        standInLock.unlock()
    }

    /// Runs on `storedChoiceQueue`. Stores the replacement only while the stored choice is the one this
    /// setup read, and publishes only if no save or later setup on this instance came after it began.
    private func commit(
        _ result: Result<Resolution?, Error>,
        stored: ChainAssetId?,
        generation: UUID
    ) -> Commit {
        guard isCurrent(generation) else {
            return .finished(.superseded)
        }

        let resolution: Resolution?
        switch result {
        case let .success(value):
            resolution = value
        case let .failure(error):
            return .finished(.failed(error))
        }

        // Another instance stored a choice after this setup read it: resolve that one.
        guard settings.stakingAsset == stored else {
            return .storedChoiceChanged
        }

        if let replacement = resolution?.replacement {
            settings.stakingAsset = replacement
        }

        // Bound to the stored choice this setup read: a choice stored later is not what the asset stands in for.
        let standIn = resolution.flatMap { resolution -> StandIn? in
            guard resolution.standsInForStoredChoice, let stored else {
                return nil
            }

            return StandIn(shown: resolution.chainAsset.chainAssetId, storedChoice: stored)
        }

        // A save on this instance from here on is written after the replacement, so it stays stored.
        let didPublish = applySetupResultAtomically(.success(resolution?.chainAsset)) { applyValue in
            guard self.isCurrent(generation) else {
                return false
            }

            applyValue()
            self.setStandIn(standIn)
            self.setUsableChainIds(resolution?.usableChainIds ?? [])

            return true
        }

        guard didPublish else {
            return .finished(.superseded)
        }

        return .finished(.committed(resolution?.chainAsset))
    }
}
