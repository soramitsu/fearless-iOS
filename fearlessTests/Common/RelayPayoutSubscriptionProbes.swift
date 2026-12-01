@testable import fearless
import Foundation
import RobinHood
import SSFModels
import XCTest

final class RelayPayoutRepository<Item: RobinHood.Identifiable>: DataProviderRepositoryProtocol {
    typealias Model = Item
    var items: [Item] = []
    var failure: Error?
    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Item]> {
        ClosureOperation {
            if let error = self.failure {
                throw error
            }; return self.items
        }
    }

    func fetchOperation(by key: @escaping () throws -> String, options _: RepositoryFetchOptions) -> BaseOperation<Item?> {
        ClosureOperation { let value = try key(); return self.items.first { $0.identifier == value } }
    }

    func fetchOperation(by keys: @escaping () throws -> [String], options _: RepositoryFetchOptions) -> BaseOperation<[Item]> {
        ClosureOperation { let values = try keys(); return self.items.filter { values.contains($0.identifier) } }
    }

    func fetchOperation(by _: RepositorySliceRequest, options: RepositoryFetchOptions) -> BaseOperation<[Item]> {
        fetchAllOperation(with: options)
    }

    func saveOperation(_: @escaping () throws -> [Item], _: @escaping () throws -> [String]) -> BaseOperation<Void> {
        XCTFail("Payout display must not write repository data"); return ClosureOperation { throw RelayPayoutProbeError.unexpected }
    }

    func saveBatchOperation(_: @escaping () throws -> [Item], _: @escaping () throws -> [String]) -> BaseOperation<Void> {
        XCTFail("No batch persistence"); return ClosureOperation { throw RelayPayoutProbeError.unexpected }
    }

    func replaceOperation(_: @escaping () throws -> [Item]) -> BaseOperation<Void> {
        XCTFail("No replacement persistence"); return ClosureOperation { throw RelayPayoutProbeError.unexpected }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { self.items.count }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        XCTFail("No deletion"); return ClosureOperation { throw RelayPayoutProbeError.unexpected }
    }
}

final class RelayPayoutStashObservable: DataProviderRepositoryObservable {
    typealias Model = StashItem
    func start(completionBlock: @escaping (Error?) -> Void) {
        completionBlock(nil)
    }

    func stop(completionBlock: @escaping (Error?) -> Void) {
        completionBlock(nil)
    }

    func addObserver(_: AnyObject, deliverOn _: DispatchQueue, executing _: @escaping ([DataProviderChange<StashItem>]) -> Void) {}
    func removeObserver(_: AnyObject) {}
}

final class RelayPayoutPayeeProvider: DataProviderProtocol {
    typealias Model = DecodedPayee
    let executionQueue = OperationQueue()
    weak var observer: AnyObject?
    var update: (([DataProviderChange<Model>]) -> Void)?
    var failure: ((Error) -> Void)?
    var removals = 0
    func fetch(by _: String, completionBlock _: ((Result<Model?, Error>?) -> Void)?) -> CompoundOperationWrapper<Model?> {
        .createWithResult(nil)
    }

    func fetch(page _: UInt, completionBlock _: ((Result<[Model], Error>?) -> Void)?) -> CompoundOperationWrapper<[Model]> {
        .createWithResult([])
    }

    func addObserver(_ observer: AnyObject, deliverOn _: DispatchQueue?, executing updateBlock: @escaping ([DataProviderChange<Model>]) -> Void, failing failureBlock: @escaping (Error) -> Void, options _: DataProviderObserverOptions) {
        self.observer = observer; update = updateBlock; failure = failureBlock
    }

    func removeObserver(_: AnyObject) {
        removals += 1; observer = nil; update = nil; failure = nil
    }

    func refresh() {}
}

final class RelayPayoutSubscriptions: RelaychainStakingLocalSubscriptionFactoryProtocol {
    var stashAddresses: [String] = []
    var payeeRequests: [(Data, ChainAsset)] = []
    var payees: [RelayPayoutPayeeProvider] = []
    let stashRepository = RelayPayoutRepository<StashItem>()
    let stashObservable = RelayPayoutStashObservable()
    let stashManager = OperationManager()
    let stashQueue = DispatchQueue(label: "relay-payout-offline-stash")
    func getStashItemProvider(for address: String, chainId: String) -> StreamableProvider<StashItem> {
        stashAddresses.append(address)
        return StreamableProvider(source: AnyStreamableSource(EmptyStreamableSource()),
                                  repository: AnyDataProviderRepository(stashRepository), observable: AnyDataProviderRepositoryObservable(stashObservable),
                                  operationManager: stashManager, serialQueue: stashQueue)
    }

    func getPayee(for accountId: Data, chainAsset: ChainAsset) throws -> AnyDataProvider<DecodedPayee> {
        payeeRequests.append((accountId, chainAsset))
        let provider = RelayPayoutPayeeProvider(); payees.append(provider); return AnyDataProvider(provider)
    }

    func getMinNominatorBondProvider(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedBigUInt> {
        throw RelayPayoutProbeError.unexpected
    }

    func getCounterForNominatorsProvider(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedU32> {
        throw RelayPayoutProbeError.unexpected
    }

    func getMaxNominatorsCountProvider(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedU32> {
        throw RelayPayoutProbeError.unexpected
    }

    func getNominationProvider(for _: Data, chainAsset _: ChainAsset) throws -> AnyDataProvider<DecodedNomination> {
        throw RelayPayoutProbeError.unexpected
    }

    func getValidatorProvider(for _: Data, chainAsset _: ChainAsset) throws -> AnyDataProvider<DecodedValidator> {
        throw RelayPayoutProbeError.unexpected
    }

    func getLedgerInfoProvider(for _: Data, chainAsset _: ChainAsset) throws -> AnyDataProvider<DecodedLedgerInfo> {
        throw RelayPayoutProbeError.unexpected
    }

    func getActiveEra(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedActiveEra> {
        throw RelayPayoutProbeError.unexpected
    }

    func getCurrentEra(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedEraIndex> {
        throw RelayPayoutProbeError.unexpected
    }

    func getTotalReward(for _: String, chain _: ChainModel, assetPrecision _: Int16) throws -> AnySingleValueProvider<TotalRewardItem> {
        throw RelayPayoutProbeError.unexpected
    }

    func getPoolMembersProvider(for _: ChainAsset, accountId _: Data) throws -> AnyDataProvider<DecodedPoolMember> {
        throw RelayPayoutProbeError.unexpected
    }
}

final class RelayPayoutBalances: AccountInfoSubscriptionAdapterProtocol {
    var requests: [(ChainAsset, Data)] = []
    weak var handler: AccountInfoSubscriptionAdapterHandler?
    func subscribe(chainAsset: ChainAsset, accountId: Data, handler: AccountInfoSubscriptionAdapterHandler?, deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool) {
        requests.append((chainAsset, accountId)); self.handler = handler
    }

    func subscribe(chainsAssets _: [ChainAsset], handler _: AccountInfoSubscriptionAdapterHandler?, deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool) {
        XCTFail("Payout uses one exact asset/account subscription")
    }

    func reset() {}
    func unsubscribe(chainAsset _: ChainAsset) {}
    func update(wallet _: fearless.MetaAccountModel) {
        XCTFail("No wallet mutation")
    }
}
