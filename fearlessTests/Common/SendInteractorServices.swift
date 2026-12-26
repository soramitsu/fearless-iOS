import BigInt
import RobinHood
import SSFModels
@testable import fearless

final class SendSubscriptionsProbe: AccountInfoSubscriptionAdapterProtocol {
    var subscriptions: [[ChainAsset]] = []
    var retainedHandlers: [AccountInfoSubscriptionAdapterHandler] = []
    weak var latestHandler: AccountInfoSubscriptionAdapterHandler?
    var retainHandlers = true
    var resetCount = 0
    func subscribe(
        chainAsset: ChainAsset,
        accountId _: Data,
        handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        subscriptions.append([chainAsset])
        latestHandler = handler
        if let handler, retainHandlers {
            retainedHandlers.append(handler)
        }
    }

    func subscribe(
        chainsAssets: [ChainAsset],
        handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        subscriptions.append(chainsAssets)
        latestHandler = handler
        if let handler, retainHandlers {
            retainedHandlers.append(handler)
        }
    }

    func reset() {
        resetCount += 1
    }

    func unsubscribe(chainAsset _: ChainAsset) {}
    func update(wallet _: MetaAccountModel) {}
}

final class SendScamProbe: ScamInfoFetching {
    private let lock = NSLock()
    private var continuations: [String: CheckedContinuation<ScamInfo?, Error>] = [:]
    var onRequest: ((String) -> Void)?
    func fetch(address: String, chain _: ChainModel) async throws -> ScamInfo? {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            continuations[address] = continuation
            lock.unlock()
            onRequest?(address)
        }
    }

    func finish(_ address: String, value: ScamInfo?) {
        lock.lock()
        let continuation = continuations.removeValue(forKey: address)
        lock.unlock()
        continuation?.resume(returning: value)
    }
}

final class SendCatalogProbe: ChainAssetFetchingProtocol {
    var result: Result<[ChainAsset], Error>?
    func fetch(
        shouldUseCache _: Bool,
        filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor],
        completionBlock: @escaping (Result<[ChainAsset], Error>?) -> Void
    ) {
        completionBlock(result)
    }

    func fetchAwaitOperation(
        shouldUseCache _: Bool,
        filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor]
    ) -> BaseOperation<[ChainAsset]> {
        ClosureOperation { try self.result?.get() ?? [] }
    }

    func fetchAwait(
        shouldUseCache _: Bool,
        filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor]
    ) async throws -> [ChainAsset] {
        try result?.get() ?? []
    }
}

struct SendRuntimeRepository: AsyncCoreDataRepository {
    typealias Model = fearless.RuntimeMetadataItem
    func fetch(by _: [String], options _: RepositoryFetchOptions) async throws -> [Model] {
        []
    }

    func fetch(by _: String, options _: RepositoryFetchOptions) async throws -> Model? {
        nil
    }

    func fetchAll(with _: RepositoryFetchOptions) async throws -> [Model] {
        []
    }

    func save(models _: [Model], deleteIds _: [String]) async {}
}

struct SendRemoteBalanceProbe: AccountInfoRemoteService {
    func fetchAccountInfos(
        for _: ChainModel,
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        [:]
    }

    func fetchAccountInfo(for _: ChainAsset, wallet _: MetaAccountModel) async throws -> AccountInfo? {
        nil
    }
}

struct SendExistentialDepositProbe: ExistentialDepositServiceProtocol {
    func fetchExistentialDeposit(
        chainAsset _: ChainAsset,
        completion: @escaping (Result<BigUInt, Error>) -> Void
    ) {
        completion(.success(1))
    }
}

final class SendAccountFetchingProbe: AccountInfoFetchingProtocol {
    func fetch(
        for chainAsset: ChainAsset,
        accountId _: Data,
        completionBlock: @escaping (ChainAsset, AccountInfo?) -> Void
    ) {
        completionBlock(chainAsset, AccountInfo(ethBalance: 1000))
    }

    func fetch(
        for _: [ChainAsset],
        wallet _: MetaAccountModel,
        completionBlock: @escaping ([ChainAsset: AccountInfo?]) -> Void
    ) {
        completionBlock([:])
    }

    func fetch(for chainAsset: ChainAsset, accountId _: Data) async throws -> (ChainAsset, AccountInfo?) {
        (
            chainAsset,
            nil
        )
    }

    func fetch(
        for _: [ChainAsset],
        wallet _: MetaAccountModel
    ) async throws -> [ChainAsset: AccountInfo?] {
        [:]
    }

    func fetchByUniqKey(
        for _: [ChainAsset],
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetKey: AccountInfo?] {
        [:]
    }
}

struct SendEmptyChainRepository: DataProviderRepositoryProtocol {
    typealias Model = ChainModel
    func fetchOperation(
        by _: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation { nil }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: RepositorySliceRequest,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func saveOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func saveBatchOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func replaceOperation(_: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { 0 }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        ClosureOperation { () }
    }
}
