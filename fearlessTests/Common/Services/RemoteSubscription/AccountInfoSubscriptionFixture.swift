import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class AccountInfoRegistryProbe: ChainRegistryProtocolStub, @unchecked Sendable {
    var available = Set<String>()
    var subscribed: [ObjectIdentifier] = []
    var unsubscribed: [ObjectIdentifier] = []
    var delivery: (([DataProviderChange<ChainModel>]) -> Void)?
    override var availableChainIds: Set<String>? {
        available
    }

    override func chainsSubscribe(_ observer: AnyObject, runningInQueue _: DispatchQueue, updateClosure: @escaping ([DataProviderChange<ChainModel>]) -> Void) {
        subscribed.append(ObjectIdentifier(observer))
        delivery = updateClosure
    }

    override func chainsUnsubscribe(_ observer: AnyObject) {
        unsubscribed.append(ObjectIdentifier(observer))
        delivery = nil
    }
}

final class AccountInfoEventProbe: EventCenterProtocol {
    private let lock = NSLock()
    private var recorded: [EventProtocol] = []
    var added: [ObjectIdentifier] = []
    var removed: [ObjectIdentifier] = []
    var events: [EventProtocol] {
        lock.lock(); defer { lock.unlock() }; return recorded
    }

    func notify(with event: EventProtocol) {
        lock.lock(); defer { lock.unlock() }; recorded.append(event)
    }

    func add(observer: EventVisitorProtocol, dispatchIn _: DispatchQueue?) {
        added.append(ObjectIdentifier(observer as AnyObject))
    }

    func remove(observer: EventVisitorProtocol) {
        removed.append(ObjectIdentifier(observer as AnyObject))
    }
}

final class AccountInfoTaskProbe {
    private let lock = NSLock()
    private var owned: [Task<Void, Never>] = []
    private var tasks: [Task<Void, Never>] {
        lock.lock(); defer { lock.unlock() }; return owned
    }

    func launch(_ operation: @escaping () async -> Void) {
        let task = Task { await operation() }
        lock.lock(); defer { lock.unlock() }; owned.append(task)
    }

    func drain() async {
        var completed = 0
        while completed < tasks.count {
            let batch = tasks
            for task in batch.dropFirst(completed) {
                await task.value
            }
            completed = batch.count
        }
    }
}

final class AccountInfoRemoteProbe: WalletRemoteSubscriptionServiceProtocol {
    struct Attachment {
        let account: Data
        let asset: ChainAsset
        let callback: RemoteSubscriptionClosure?
        let result: String?
    }

    struct Detachment {
        let id: String
        let key: String
    }

    private let lock = NSLock()
    private var attached: [Attachment] = []
    private var detached: [Detachment] = []
    private var pending: [(CheckedContinuation<String?, Never>, String?)] = []
    private var held = false
    private var nilResult = false
    private var onAttach: (() -> Void)?
    var detachError: Error?
    var attachments: [Attachment] {
        lock.lock(); defer { lock.unlock() }; return attached
    }

    var detachments: [Detachment] {
        lock.lock(); defer { lock.unlock() }; return detached
    }

    func configure(held: Bool = false, nilResult: Bool = false, onAttach: (() -> Void)? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.held = held
        self.nilResult = nilResult
        self.onAttach = onAttach
    }

    func attachToAccountInfo(of accountId: AccountId, chainAsset: ChainAsset, queue _: DispatchQueue?, closure: RemoteSubscriptionClosure?) async -> String? {
        await withCheckedContinuation { continuation in
            lock.lock()
            let result = nilResult ? nil : "subscription-\(attached.count + 1)"
            attached.append(Attachment(account: accountId, asset: chainAsset, callback: closure, result: result))
            let callback = onAttach
            let shouldHold = held
            if shouldHold {
                pending.append((continuation, result))
            }
            lock.unlock()
            callback?()
            if !shouldHold {
                continuation.resume(returning: result)
            }
        }
    }

    func releasePending() {
        lock.lock()
        let captured = pending
        pending.removeAll()
        held = false
        lock.unlock()
        for (continuation, result) in captured {
            continuation.resume(returning: result)
        }
    }

    func detachFromAccountInfo(for subscriptionId: String, chainAssetKey: ChainAssetKey, queue _: DispatchQueue?, closure: RemoteSubscriptionClosure?) {
        lock.lock()
        detached.append(Detachment(id: subscriptionId, key: chainAssetKey))
        let error = detachError
        lock.unlock()
        closure?(error.map { .failure($0) } ?? .success(()))
    }
}

@MainActor
final class AccountInfoSubscriptionFixture {
    let registry = AccountInfoRegistryProbe()
    let substrate = AccountInfoRemoteProbe()
    let ethereum = AccountInfoRemoteProbe()
    let events = AccountInfoEventProbe()
    let tasks = AccountInfoTaskProbe()
    let wallet: fearless.MetaAccountModel
    var service: AccountInfoUpdatingService?

    init(wallet: fearless.MetaAccountModel? = nil) {
        self.wallet = wallet ?? Self.wallet()
        let tasks = tasks
        service = AccountInfoUpdatingService(
            selectedAccount: self.wallet, chainRegistry: registry, remoteSubscriptionService: substrate,
            ethereumRemoteSubscriptionService: ethereum, logger: nil, eventCenter: events,
            environment: AccountInfoUpdatingEnvironment(launch: { tasks.launch($0) })
        )
    }

    static func wallet(byte: UInt8 = 0x11, compatible: Bool = true) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: "subscription-wallet-\(byte)", name: "Subscription wallet", substrateAccountId: compatible ? Data(repeating: byte, count: 32) : nil,
            substrateCryptoType: 0, substratePublicKey: compatible ? Data(repeating: byte, count: 32) : nil,
            ethereumAddress: compatible ? Data(repeating: byte, count: 20) : nil, ethereumPublicKey: compatible ? Data(repeating: byte, count: 64) : nil,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: true, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: true, favouriteChainIds: []
        )
    }

    static func chain(_ id: String = "subscription-chain", assets: [String] = ["0"], ethereum: Bool = false) -> ChainModel {
        let models = Set(assets.map { SendPresenterFixture.chainAsset(chainId: id, symbol: "TOK", precision: 12, assetId: $0).asset })
        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: id,
            paraId: nil,
            name: id,
            assets: models,
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            options: ethereum ? [.ethereum] : nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    func start(_ chains: [ChainModel], available: Set<String>? = nil) async throws {
        registry.available = available ?? Set(chains.map(\.chainId))
        try XCTUnwrap(service).setup()
        try XCTUnwrap(registry.delivery)(chains.map { .insert(newItem: $0) })
        await tasks.drain()
    }

    func deliver(_ changes: [DataProviderChange<ChainModel>]) async throws {
        try XCTUnwrap(registry.delivery)(changes)
        await tasks.drain()
    }

    func cleanup() async {
        substrate.releasePending()
        ethereum.releasePending()
        await tasks.drain()
        service?.throttle()
        service = nil
        await tasks.drain()
    }
}

@MainActor
class AccountInfoSubscriptionCase: XCTestCase {
    private var fixtures: [AccountInfoSubscriptionFixture] = []
    func fixture(wallet: fearless.MetaAccountModel? = nil) -> AccountInfoSubscriptionFixture {
        let result = AccountInfoSubscriptionFixture(wallet: wallet)
        fixtures.append(result)
        return result
    }

    override func tearDown() async throws {
        for fixture in fixtures.reversed() {
            await fixture.cleanup()
        }
        fixtures.removeAll()
        try await super.tearDown()
    }
}
