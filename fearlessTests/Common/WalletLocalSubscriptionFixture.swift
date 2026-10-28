import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class WalletLocalSubscriptionFixture {
    static let account = Data(repeating: 7, count: 32)
    let factory: WalletLocalSubscriptionProbe
    let subscriber: WalletLocalSubscriberProbe
    let asset: ChainAsset

    init(
        type: SubstrateAssetType? = .normal,
        ethereum: Bool = false,
        sora: Bool = false,
        realRuntime: Bool = false,
        requestedAsset: ChainAsset? = nil
    ) throws {
        factory = try WalletLocalSubscriptionProbe(realRuntime: realRuntime)
        subscriber = WalletLocalSubscriberProbe(factory)
        asset = requestedAsset ?? AccountFetchingFixture.assets(types: [type], ethereum: ethereum, sora: sora)[0]
    }

    func subscribe(_ test: XCTestCase, notifyJustWhenUpdated: Bool = false) throws {
        let ready = test.expectation(description: "Real streamable provider registered repository observer")
        factory.observable.onRegistered = { ready.fulfill() }
        let provider = subscriber.subscribeToAccountInfoProvider(
            for: Self.account, chainAsset: asset, notifyJustWhenUpdated: notifyJustWhenUpdated
        )
        XCTAssertTrue(provider === factory.provider)
        test.wait(for: [ready], timeout: 2)
        factory.queue.sync {}
    }

    func emit(
        _ test: XCTestCase,
        _ changes: [DataProviderChange<AccountInfoStorageWrapper>],
        expectedDeliveries: Int = 1
    ) {
        let delivered = test.expectation(description: "Storage update delivered")
        delivered.expectedFulfillmentCount = expectedDeliveries
        subscriber.onEvent = { delivered.fulfill() }
        factory.observable.emit(changes)
        test.wait(for: [delivered], timeout: 2)
        subscriber.onEvent = nil
    }

    func data(_ json: Any) throws -> AccountInfoStorageWrapper {
        AccountInfoStorageWrapper(
            identifier: "wallet-local-contract",
            data: try JSONSerialization.data(withJSONObject: json, options: .fragmentsAllowed)
        )
    }

    var normal: [String: Any] {
        ["nonce": "3", "consumers": "4", "providers": "5",
         "data": ["free": "1000", "reserved": "200", "miscFrozen": "30", "feeFrozen": "40"]]
    }

    var orml: [String: Any] { ["free": "1000", "reserved": "200", "frozen": "40"] }
    var equilibrium: [String: Any] {
        ["nonce": "0", "consumers": "0", "providers": "1", "sufficients": "0",
         "data": ["V0", ["balance": [["1", ["Positive", "1000"]]]]]]
    }

    var assetsAccount: [String: Any] { ["balance": "1000", "isFrozen": false, "reason": ["Consumer"]] }
}

final class WalletLocalSubscriberProbe: WalletLocalStorageSubscriber, WalletLocalSubscriptionHandler {
    struct Event {
        let result: Result<AccountInfo?, Error>
        let accountId: Data
        let asset: ChainAsset
    }

    let factory: WalletLocalSubscriptionProbe
    var walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol { factory }
    var events: [Event] = []
    var onEvent: (() -> Void)?
    init(_ factory: WalletLocalSubscriptionProbe) { self.factory = factory }
    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        events.append(Event(result: result, accountId: accountId, asset: chainAsset))
        onEvent?()
    }
}

final class WalletLocalSubscriptionProbe: WalletLocalSubscriptionFactoryProtocol {
    let queue = DispatchQueue(label: "wallet-local-subscription-contract")
    var processingQueue: DispatchQueue? { queue }
    let operationManager: OperationManagerProtocol
    let observable = WalletLocalObservableProbe()
    let repository = WalletLocalRepositoryProbe()
    let runtime: AccountFetchingRuntime
    let provider: StreamableProvider<AccountInfoStorageWrapper>
    var providerFailure: Error?
    var hasRuntime = true
    var requests: [(Data, ChainAsset)] = []
    var runtimeRequests: [String] = []
    init(realRuntime: Bool = false) throws {
        runtime = try AccountFetchingRuntime(realRuntime: realRuntime)
        operationManager = OperationManager(operationQueue: OperationQueue())
        provider = StreamableProvider(
            source: AnyStreamableSource(EmptyStreamableSource()),
            repository: AnyDataProviderRepository(repository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: operationManager,
            serialQueue: queue
        )
    }

    func getAccountProvider(
        for accountId: AccountId,
        chainAsset: ChainAsset
    ) throws -> StreamableProvider<AccountInfoStorageWrapper> {
        requests.append((accountId, chainAsset))
        if let providerFailure { throw providerFailure }
        return provider
    }

    func getRuntimeProvider(for chainId: ChainModel.Id) -> RuntimeProviderProtocol? {
        runtimeRequests.append(chainId)
        return hasRuntime ? runtime : nil
    }
}
