import Foundation
import RobinHood
import SSFModels
import SSFUtils
@testable import fearless

class CrowdloanListReadObserver<T> {
    private var update: (([DataProviderChange<T>]) -> Void)?
    private var failure: ((Error) -> Void)?
    private var delivery: DispatchQueue?
    private var identity: ObjectIdentifier?
    var additions = 0
    var removals = 0
    var refreshes = 0
    var options: DataProviderObserverOptions?
    let executionQueue = OperationQueue()

    func addObserver(
        _ observer: AnyObject,
        deliverOn queue: DispatchQueue?,
        executing updateBlock: @escaping ([DataProviderChange<T>]) -> Void,
        failing failureBlock: @escaping (Error) -> Void,
        options: DataProviderObserverOptions
    ) {
        additions += 1
        identity = ObjectIdentifier(observer)
        delivery = queue
        update = updateBlock
        failure = failureBlock
        self.options = options
    }

    func removeObserver(_ observer: AnyObject) {
        guard identity == ObjectIdentifier(observer) else { return }
        removals += 1
        identity = nil
        update = nil
        failure = nil
    }

    func refresh() {
        refreshes += 1
    }

    func emit(_ changes: [DataProviderChange<T>]) async {
        guard let callback = update else { return }
        await withCheckedContinuation { continuation in
            dispatchInQueueWhenPossible(delivery) {
                callback(changes)
                continuation.resume()
            }
        }
    }

    func fail(_ error: Error) async {
        guard let callback = failure else { return }
        await withCheckedContinuation { continuation in
            dispatchInQueueWhenPossible(delivery) {
                callback(error)
                continuation.resume()
            }
        }
    }
}

final class CrowdloanListReadValue<T>: CrowdloanListReadObserver<T>, SingleValueProviderProtocol {
    typealias Model = T
    func fetch(with _: ((Result<T?, Error>?) -> Void)?) -> CompoundOperationWrapper<T?> {
        .createWithResult(nil)
    }
}

final class CrowdloanListReadBlock: CrowdloanListReadObserver<DecodedBlockNumber>, DataProviderProtocol {
    typealias Model = DecodedBlockNumber
    func fetch(by _: String, completionBlock _: ((Result<Model?, Error>?) -> Void)?)
        -> CompoundOperationWrapper<Model?> {
        .createWithResult(nil)
    }

    func fetch(page _: UInt, completionBlock _: ((Result<[Model], Error>?) -> Void)?)
        -> CompoundOperationWrapper<[Model]> {
        .createWithResult([])
    }
}

final class CrowdloanListReadLocal: CrowdloanLocalSubscriptionFactoryProtocol {
    var blocks: [String: CrowdloanListReadBlock] = [:]
    var requests: [String] = []
    var error: Error?
    func getBlockNumberProvider(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedBlockNumber> {
        requests.append(chainId)
        if let error {
            throw error
        }
        let provider = blocks[chainId] ?? CrowdloanListReadBlock()
        blocks[chainId] = provider
        return AnyDataProvider(provider)
    }

    func getCrowdloanFundsProvider(
        for _: ParaId,
        chainId _: ChainModel.Id
    ) throws -> AnyDataProvider<DecodedCrowdloanFunds> {
        throw NSError(domain: "unexpected-crowdloan-funds-subscription", code: 1)
    }
}

final class CrowdloanListReadJson: JsonDataProviderFactoryProtocol {
    var requests: [URL] = []
    var providers: [URL: CrowdloanListReadValue<CrowdloanDisplayInfoList>] = [:]
    var error: Error?
    func getJson<T: Codable & Equatable>(for url: URL) throws -> AnySingleValueProvider<T> {
        requests.append(url)
        if let error {
            throw error
        }
        let provider = providers[url] ?? CrowdloanListReadValue<CrowdloanDisplayInfoList>()
        providers[url] = provider
        guard let typed = provider as? CrowdloanListReadValue<T> else {
            throw NSError(domain: "unexpected-json-model", code: 1)
        }
        return AnySingleValueProvider(typed)
    }
}

final class CrowdloanListReadRemote: CrowdloanRemoteSubscriptionServiceProtocol {
    var attachments: [(String, UUID?)] = []
    var detachments: [(UUID, String)] = []
    var returnNil = false
    func attach(
        for chainId: ChainModel.Id,
        runningCompletionIn _: DispatchQueue?,
        completion _: RemoteSubscriptionClosure?
    ) -> UUID? {
        let identifier = returnNil ? nil : UUID()
        attachments.append((chainId, identifier))
        return identifier
    }

    func detach(
        for subscriptionId: UUID,
        chainId: ChainModel.Id,
        runningCompletionIn _: DispatchQueue?,
        completion _: RemoteSubscriptionClosure?
    ) {
        detachments.append((subscriptionId, chainId))
    }
}

final class CrowdloanListReadBalances: AccountInfoSubscriptionAdapterProtocol {
    weak var handler: AccountInfoSubscriptionAdapterHandler?
    var assets: [[ChainAsset]] = []
    var resets = 0
    func subscribe(
        chainAsset: ChainAsset, accountId _: Data, handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool
    ) {
        assets.append([chainAsset])
        self.handler = handler
    }

    func subscribe(
        chainsAssets: [ChainAsset], handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool
    ) {
        assets.append(chainsAssets)
        self.handler = handler
    }

    func reset() {
        resets += 1
    }

    func unsubscribe(chainAsset _: ChainAsset) {}
    func update(wallet _: MetaAccountModel) {}
}
