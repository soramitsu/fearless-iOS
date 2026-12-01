import Foundation
import SSFModels
import FearlessWalletConnect
import XCTest
@testable import fearless

class CoordinatorApplicationProbe: ApplicationServiceProtocol {
    var setups = 0
    var throttles = 0
    func setup() {
        setups += 1
    }

    func throttle() {
        throttles += 1
    }
}

final class CoordinatorAccountInfoProbe: CoordinatorApplicationProbe, AccountInfoUpdatingServiceProtocol {
    var wallets: [fearless.MetaAccountModel] = []
    var updateThreads: [Bool] = []
    func update(selectedMetaAccount: fearless.MetaAccountModel) {
        wallets.append(selectedMetaAccount)
        updateThreads.append(Thread.isMainThread)
    }
}

final class CoordinatorAssetsProbe: CoordinatorApplicationProbe, WalletAssetsObserver {
    var wallets: [fearless.MetaAccountModel] = []
    var visibilityCalls = 0
    var onUpdate: ((fearless.MetaAccountModel) -> Void)?
    func update(wallet: fearless.MetaAccountModel) {
        wallets.append(wallet)
        onUpdate?(wallet)
    }

    func updateVisibility(wallet: fearless.MetaAccountModel?, chainAssets _: [ChainAsset]) async -> fearless.MetaAccountModel {
        visibilityCalls += 1
        XCTFail("Lifecycle coordinator must not rewrite asset visibility")
        return wallet ?? AccountGenerator.generateMetaAccount()
    }
}

final class CoordinatorWalletConnectProbe: CoordinatorApplicationProbe, WalletConnectService {
    func disconnectAll() async throws {}
    func isPending(request _: Request) async -> Bool { false }
    func legacySessionsNeedingReconnect() -> [WalletConnectLegacySession] { [] }

    var sessionMutationCalls = 0
    func set(listener _: WalletConnectServiceDelegate) {
        sessionMutationCalls += 1
    }

    func connect(uri _: String) async throws {
        sessionMutationCalls += 1
    }

    func disconnect(topic _: String) async throws {
        sessionMutationCalls += 1
    }

    func getSessions() -> [Session] {
        []
    }

    func submit(proposalDecision _: WalletConnectProposalDecision) async throws {
        sessionMutationCalls += 1
    }

    func submit(signDecision _: WalletConnectSignDecision) async throws {
        sessionMutationCalls += 1
    }
}

final class CoordinatorSyncProbe: ScamSyncServiceProtocol, PolkaswapSettingsSyncServiceProtocol {
    var calls = 0
    func syncUp() {
        calls += 1
    }
}

final class CoordinatorPricesProbe: PricesServiceProtocol {
    var setups = 0
    var updates = 0
    func setup() {
        setups += 1
    }

    func updatePrices() {
        updates += 1
    }
}

final class CoordinatorNotificationProbe: NotificationCenter, @unchecked Sendable {
    var names: [NSNotification.Name?] = []
    var removed = 0
    override func addObserver(forName name: NSNotification.Name?, object: Any?, queue: OperationQueue?, using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
        names.append(name)
        return super.addObserver(forName: name, object: object, queue: queue, using: block)
    }

    override func removeObserver(_ observer: Any) {
        removed += 1
        super.removeObserver(observer)
    }
}

final class CoordinatorMnemonicProbe: UniversalWalletRootMnemonicProviding {
    private let lock = NSLock()
    private var records: [fearless.MetaAccountModel] = []
    private var response: Swift.Result<String?, Error> = .success(nil)
    private var gate: DispatchSemaphore?
    private var active = 0
    var wallets: [fearless.MetaAccountModel] {
        lock.lock(); defer { lock.unlock() }; return records
    }

    var activeCalls: Int {
        lock.lock(); defer { lock.unlock() }; return active
    }

    func configure(_ response: Swift.Result<String?, Error>, gate: DispatchSemaphore? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.response = response
        self.gate = gate
    }

    func rootMnemonic(for wallet: fearless.MetaAccountModel) throws -> String? {
        lock.lock()
        records.append(wallet)
        active += 1
        let captured = response
        let pending = gate
        lock.unlock()
        defer { lock.lock(); active -= 1; lock.unlock() }
        if let pending, pending.wait(timeout: .now() + 3) != .success {
            throw NSError(domain: "coordinator.fixture.gate", code: 1)
        }
        return try captured.get()
    }
}

final class CoordinatorProvisionProbe {
    private let lock = NSLock()
    private var records: [(fearless.MetaAccountModel, String)] = []
    private var returned: fearless.MetaAccountModel?
    private var failure: Error?
    var calls: [(fearless.MetaAccountModel, String)] {
        lock.lock(); defer { lock.unlock() }; return records
    }

    func configure(wallet: fearless.MetaAccountModel? = nil, error: Error? = nil) {
        lock.lock(); defer { lock.unlock() }
        returned = wallet
        failure = error
    }

    func provision(_ wallet: fearless.MetaAccountModel, mnemonic: String) throws -> fearless.MetaAccountModel {
        lock.lock(); defer { lock.unlock() }
        records.append((wallet, mnemonic))
        if let failure {
            throw failure
        }
        return returned ?? wallet
    }
}

@MainActor
final class CoordinatorLifecycleFixture {
    let queue = OperationQueue()
    let background = DispatchQueue(label: "coordinator.fixture.provisioning", qos: .utility)
    let provisioningTasks = DispatchGroup()
    let settings: SelectedWalletSettings
    let account = CoordinatorAccountInfoProbe()
    let phishing = CoordinatorApplicationProbe()
    let scam = CoordinatorSyncProbe()
    let polkaswap = CoordinatorSyncProbe()
    let connections = CoordinatorWalletConnectProbe()
    let assets = CoordinatorAssetsProbe()
    let prices = CoordinatorPricesProbe()
    let center = CoordinatorNotificationProbe()
    let mnemonic = CoordinatorMnemonicProbe()
    let provisioning = CoordinatorProvisionProbe()
    var registryStarts = 0
    var legacyStarts = 0
    var legacyStops = 0
    var coordinator: ServiceCoordinator?
    private var gates: [DispatchSemaphore] = []

    init(wallet: fearless.MetaAccountModel? = nil) throws {
        settings = SelectedWalletSettings(storageFacade: UserDataStorageTestFacade(), operationQueue: queue)
        if let wallet {
            try AccountCreationHelper.selectMetaAccount(wallet, settings: settings)
        }
        let provisioner = provisioning
        let work = background
        let tasks = provisioningTasks
        let unlock = WalletAuthorizedUnlock(notificationCenter: NotificationCenter())
        unlock.recordUnlock()
        let environment = ServiceCoordinatorEnvironment(
            startRegistry: { [weak self] in self?.registryStarts += 1 },
            startLegacyTon: { [weak self] in self?.legacyStarts += 1 },
            stopLegacyTon: { [weak self] in self?.legacyStops += 1 },
            provisionAccounts: { wallet, root, _ in try provisioner.provision(wallet, mnemonic: root.mnemonic) },
            launchProvisioning: { operation in
                tasks.enter()
                work.async {
                    Task {
                        defer { tasks.leave() }
                        await operation()
                    }
                }
            }
        )
        coordinator = ServiceCoordinator(
            walletSettings: settings, accountInfoService: account, githubPhishingService: phishing,
            scamSyncService: scam, polkaswapSettingsService: polkaswap, walletConnect: connections,
            walletAssetsObserver: assets, pricesService: prices, bitcoinMnemonicProvider: mnemonic,
            authorizedUnlock: unlock, allWallets: { [] }, notificationCenter: center, environment: environment
        )
    }

    static func wallet(id: String = "coordinator-wallet") -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: id, name: "Coordinator wallet", substrateAccountId: Data(repeating: 0x11, count: 32),
            substrateCryptoType: 0, substratePublicKey: Data(repeating: 0x11, count: 32),
            ethereumAddress: Data(repeating: 0x22, count: 20), ethereumPublicKey: Data(repeating: 0x33, count: 64),
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: true, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: true, favouriteChainIds: []
        )
    }

    func gate() -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        gates.append(gate)
        return gate
    }

    func wait(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(condition(), "Expected lifecycle boundary not reached", file: file, line: line)
    }

    func select(_ wallet: fearless.MetaAccountModel) throws {
        try AccountCreationHelper.selectMetaAccount(wallet, settings: settings)
    }

    func drain() async {
        await withCheckedContinuation { continuation in
            provisioningTasks.notify(queue: background) { [queue] in
                queue.waitUntilAllOperationsAreFinished()
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    func cleanup() async {
        queue.isSuspended = false
        for gate in gates {
            for _ in 0 ..< 4 {
                gate.signal()
            }
        }
        coordinator?.throttle()
        await drain()
        XCTAssertEqual(mnemonic.activeCalls, 0)
        coordinator = nil
    }
}
