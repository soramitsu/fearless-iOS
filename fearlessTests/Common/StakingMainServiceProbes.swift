import BigInt
import RobinHood
import SoraFoundation
import SSFModels
import SSFRuntimeCodingService
@testable import fearless

final class StakingMainApplication: ApplicationHandlerProtocol {
    weak var delegate: ApplicationHandlerDelegate?
}

final class StakingMainParachainLocal: ParachainStakingLocalSubscriptionFactoryProtocol {
    let candidates = RelaySubscriptionProvider<DecodedParachainStakingCandidate>()
    let delegator = RelaySubscriptionProvider<DecodedParachainDelegatorState>()
    let scheduled = RelaySubscriptionProvider<DecodedParachainScheduledRequests>()
    func getCandidatePool(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedParachainStakingCandidate> {
        AnyDataProvider(candidates)
    }

    func getDelegatorState(chainAsset _: ChainAsset, accountId _: AccountId) throws
        -> AnyDataProvider<DecodedParachainDelegatorState> { AnyDataProvider(delegator) }
    func getDelegationScheduledRequests(chainAsset _: ChainAsset, accountId _: AccountId) throws
        -> AnyDataProvider<DecodedParachainScheduledRequests> { AnyDataProvider(scheduled) }
}

final class StakingMainEra: EraValidatorServiceProtocol {
    var setups = 0
    var throttles = 0
    var operations: [BaseOperation<EraStakersInfo>] = []
    func setup() { setups += 1 }
    func throttle() { throttles += 1 }
    func fetchInfoOperation() -> BaseOperation<EraStakersInfo> {
        let operation = ClosureOperation<EraStakersInfo> {
            EraStakersInfo(activeEra: 9, validators: RewardEngineFixture.validators)
        }
        operations.append(operation); return operation
    }
}

final class StakingMainNetwork: NetworkStakingInfoOperationFactoryProtocol {
    var operations: [BaseOperation<NetworkStakingInfo>] = []
    static var value: NetworkStakingInfo {
        .relaychain(
            baseInfo: BaseStakingInfo(lockUpPeriod: 28, minimalBalance: 100, minStakeAmongActiveNominators: 200),
            relaychainInfo: RelaychainStakingInfo(
                stakingDuration: StakingDuration(session: 600, era: 3600, unlocking: 86400),
                totalStake: 1234, activeNominatorsCount: 17
            )
        )
    }

    func networkStakingOperation(for _: EraValidatorServiceProtocol, runtimeService _: RuntimeCodingServiceProtocol)
        -> CompoundOperationWrapper<NetworkStakingInfo> {
        let operation = ClosureOperation<NetworkStakingInfo> { Self.value }
        operations.append(operation); return CompoundOperationWrapper(targetOperation: operation)
    }
}

final class StakingMainCatalog: ChainAssetFetchingProtocol {
    var completions: [(Result<[ChainAsset], Error>?) -> Void] = []
    var filters: [[ChainAssetsFetching.Filter]] = []
    func fetch(
        shouldUseCache _: Bool, filters: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor],
        completionBlock: @escaping (Result<[ChainAsset], Error>?) -> Void
    ) { self.filters.append(filters); completions.append(completionBlock) }
    func fetchAwaitOperation(
        shouldUseCache _: Bool, filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor]
    ) -> BaseOperation<[ChainAsset]> { ClosureOperation { [] } }
    func fetchAwait(
        shouldUseCache _: Bool, filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor]
    ) async throws -> [ChainAsset] { [] }
}

final class StakingMainControllerFactory: AccountProviderFactoryProtocol {
    let operationManager: OperationManagerProtocol
    let storage: StorageFacadeProtocol
    private let queue = DispatchQueue(label: "staking-main-controller-contract")

    init(storage: StorageFacadeProtocol, manager: OperationManagerProtocol) {
        self.storage = storage
        operationManager = manager
    }

    func createStreambleProvider(for accountId: AccountId) -> StreamableProvider<MetaAccountModel> {
        let repository = AccountRepositoryFactory(storageFacade: storage).createMetaAccountRepository(
            for: NSPredicate.filterAccountItemByAccountId(accountId), sortDescriptors: []
        )
        return StreamableProvider(
            source: AnyStreamableSource(EmptyStreamableSource()), repository: repository,
            observable: AnyDataProviderRepositoryObservable(StakingMainControllerObservable()),
            operationManager: operationManager, serialQueue: queue
        )
    }

    func drain() { queue.sync {} }
}

final class StakingMainControllerObservable: DataProviderRepositoryObservable {
    typealias Model = MetaAccountModel
    func start(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func stop(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func addObserver(
        _: AnyObject, deliverOn _: DispatchQueue,
        executing _: @escaping ([DataProviderChange<MetaAccountModel>]) -> Void
    ) {}
    func removeObserver(_: AnyObject) {}
}
