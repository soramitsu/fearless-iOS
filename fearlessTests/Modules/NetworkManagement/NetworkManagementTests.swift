//import XCTest
//@testable import fearless
//import SoraKeystore
//import SoraFoundation
//import IrohaCrypto
//import RobinHood
//import Cuckoo
//
//class NetworkManagementTests: XCTestCase {
//
//    func testInitialSetup() {
//        // given
//
//        let facade = UserDataStorageTestFacade()
//        let settings = InMemorySettingsManager()
//        
//        settings.selectedConnection = ConnectionItem.supportedConnections.first!
//
//        let managedConnections = ConnectionItem.supportedConnections.enumerated().map { (index, item) in
//            return ManagedConnectionItem(title: item.title,
//                                         url: URL(string: item.identifier)!,
//                                         type: item.type,
//                                         order: Int16(index))
//        }
//
//        let mapper = ManagedConnectionItemMapper()
//        let connectionsRepository: CoreDataRepository<ManagedConnectionItem, CDChain> = facade.createRepository(mapper: AnyCoreDataMapper(mapper))
//        let operation = connectionsRepository.saveOperation({ managedConnections }, { [] })
//
//        OperationQueue().addOperations([operation], waitUntilFinished: true)
//
//        let observer: CoreDataContextObservable<ManagedConnectionItem, CDChain> =
//            CoreDataContextObservable(service: facade.databaseService,
//                                                 mapper: AnyCoreDataMapper(mapper),
//                                                 predicate: { _ in true })
//        let repository = facade.createRepository(filter: nil,
//                                                 sortDescriptors: [NSSortDescriptor.connectionsByOrder],
//                                                 mapper: AnyCoreDataMapper(mapper))
//
//        let accountsRepository = AccountRepositoryFactory.createManagedRepository(for: facade)
//
//        let view = MockNetworkManagementViewProtocol()
//        let wireframe = MockNetworkManagementWireframeProtocol()
//
//        let reloadExpectation = XCTestExpectation()
//
//        // selected connection + default connections + custom connections
//        reloadExpectation.expectedFulfillmentCount = 3
//
//        stub(view) { stub in
//            when(stub).isSetup.get.thenReturn(false, true)
//            when(stub).reload().then {
//                reloadExpectation.fulfill()
//            }
//        }
//
//        let eventCenter = MockEventCenterProtocol()
//
//        let completionExpectation = XCTestExpectation()
//
//        stub(eventCenter) { stub in
//            when(stub).add(observer: any(), dispatchIn: any()).thenDoNothing()
//            when(stub).notify(with: any()).then { _ in
//                completionExpectation.fulfill()
//            }
//        }
//
//        let viewModelFactory = ManagedConnectionViewModelFactory()
//        let presenter = NetworkManagementPresenter(localizationManager: LocalizationManager.shared,
//                                                   viewModelFactory: viewModelFactory)
//        let interactor = NetworkManagementInteractor(connectionsRepository: AnyDataProviderRepository(repository),
//                                                     connectionsObservable: AnyDataProviderRepositoryObservable(observer),
//                                                     accountsRepository: AnyDataProviderRepository(accountsRepository),
//                                                     settings: settings,
//                                                     operationManager: OperationManager(),
//                                                     eventCenter: eventCenter)
//
//        presenter.view = view
//        presenter.wireframe = wireframe
//        presenter.interactor = interactor
//        interactor.presenter = presenter
//
//        // when
//
//        presenter.setup()
//
//        // then
//
//        wait(for: [reloadExpectation], timeout: Constants.defaultExpectationDuration)
//
//    }
//}

import RobinHood
import SoraFoundation
import SSFModels
import WalletConnectSign
import XCTest
@testable import fearless

/// A network filter on a network the catalog withdrew shows every network instead of an empty list, and the
/// network management list never offers a chain the mapper disabled.
final class NetworkManagmentAvailabilityTests: XCTestCase {
    func testAFilterOnAMissingOrDisabledNetworkShowsEveryNetwork() {
        let enabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let disabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2).replacingDisabled(true)
        let chains = [enabled, disabled]

        let kept = NetworkManagmentFilter.offered(.chain(enabled.chainId), chains: chains)
        XCTAssertEqual(kept.identifier, enabled.chainId)
        XCTAssertEqual(NetworkManagmentFilter.offered(.chain(disabled.chainId), chains: chains).identifier, "all")
        XCTAssertEqual(NetworkManagmentFilter.offered(.chain("gone"), chains: chains).identifier, "all")
        XCTAssertEqual(NetworkManagmentFilter.offered(.popular, chains: chains).identifier, "popular")
    }

    func testNetworkManagementLeavesOutChainsTheMapperDisabled() {
        let enabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let disabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2).replacingDisabled(true)
        let factory = RecordingViewModelFactory()
        let presenter = NetworkManagmentPresenter(
            wallet: AccountGenerator.generateMetaAccount(),
            interactor: InertInteractor(),
            router: InertRouter(),
            moduleOutput: nil,
            logger: Logger.shared,
            viewModelFactory: factory,
            contextTag: nil,
            localizationManager: LocalizationManager.shared
        )

        presenter.didReceiveChains(result: .success([enabled, disabled]))

        XCTAssertEqual(factory.chains.map(\.chainId), [enabled.chainId])
    }

    private final class RecordingViewModelFactory: NetworkManagmentViewModelFactory {
        private(set) var chains: [ChainModel] = []

        func createViewModel(
            wallet _: MetaAccountModel,
            chains: [ChainModel],
            selectedFilter _: NetworkManagmentFilter?,
            initialFilter: NetworkManagmentFilter,
            searchText _: String?,
            locale _: Locale
        ) -> NetworkManagmentViewModel {
            self.chains = chains
            return NetworkManagmentViewModel(activeFilter: initialFilter, cells: [])
        }
    }

    private final class InertInteractor: NetworkManagmentInteractorInput {
        func setup(with _: NetworkManagmentInteractorOutput) {}
        func didTapFavoutite(with _: String) {}
        func didSelect(_: String) {}
    }

    private final class InertRouter: NetworkManagmentRouterInput {
        func dismiss(view _: ControllerBackedProtocol?) {}
    }
}

/// The wallet applies its network filter to the chains as they are now: a filtered network that chain sync
/// disables shows every network, and the filter applies again once the network is repaired.
final class WalletMainContainerFilterRefreshTests: XCTestCase {
    func testAFilteredNetworkDisabledAndRepairedReachesTheWalletAgain() {
        let filtered = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let other = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2)
        let chains = ScriptedRepository<ChainModel>([filtered, other])
        let eventCenter = EventCenter()
        let output = RecordingOutput()
        let interactor = WalletMainContainerInteractor(
            accountRepository: AnyDataProviderRepository(ScriptedRepository<MetaAccountModel>([])),
            chainRepository: AnyDataProviderRepository(chains),
            wallet: AccountGenerator.generateMetaAccount().replacingNetworkManagmentFilter(filtered.chainId),
            operationQueue: OperationQueue(),
            eventCenter: eventCenter,
            deprecatedAccountsCheckService: NoDeprecations(),
            applicationHandler: ApplicationHandler(),
            walletConnectService: InertWalletConnect(),
            featureToggleService: NoFeatureToggles(),
            walletRecordsInspector: NoWalletRecords(),
            walletRecordsNoticeTracker: NoNotices()
        )

        interactor.setup(with: output)
        XCTAssertTrue(output.wait(forSelections: 1))
        XCTAssertEqual(output.applied.last, filtered.chainId)

        chains.models = [filtered.replacingDisabled(true), other]
        eventCenter.notify(with: ChainSyncDidComplete(newOrUpdatedChains: [filtered.replacingDisabled(true)], removedChains: []))
        XCTAssertTrue(output.wait(forSelections: 2), "Sync disabled the filtered network and nothing read the chains again")
        XCTAssertEqual(output.applied.last, "all")

        chains.models = [filtered, other]
        eventCenter.notify(with: ChainsUpdatedEvent(updatedChains: [filtered]))
        XCTAssertTrue(output.wait(forSelections: 3), "A repaired network was never read again")
        XCTAssertEqual(output.applied.last, filtered.chainId)
        XCTAssertTrue(output.allOnMain)
    }

    func testAnOlderReadFinishingLastDoesNotReplaceTheNewerOne() {
        let filtered = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let other = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2)
        let chains = ScriptedRepository<ChainModel>([filtered, other])
        let eventCenter = EventCenter()
        let output = RecordingOutput()
        let interactor = makeInteractor(chains: chains, filter: filtered.chainId, eventCenter: eventCenter)
        interactor.setup(with: output)
        XCTAssertTrue(output.wait(forSelections: 1))

        // The read after the disable is held, with the chains as they were when it ran, until the read after
        // the repair has delivered.
        let release = DispatchSemaphore(value: 0)
        let staleDelivered = expectation(description: "stale delivery processed on main")
        chains.holdNextFetch(until: release, afterDelivery: { staleDelivered.fulfill() })
        chains.models = [filtered.replacingDisabled(true), other]
        eventCenter.notify(with: ChainSyncDidComplete(newOrUpdatedChains: [filtered.replacingDisabled(true)], removedChains: []))
        XCTAssertTrue(chains.waitForHeldFetch())
        chains.models = [filtered, other]
        eventCenter.notify(with: ChainsUpdatedEvent(updatedChains: [filtered]))
        XCTAssertTrue(output.wait(forSelections: 2))
        release.signal()

        wait(for: [staleDelivered], timeout: 10)
        XCTAssertEqual(output.applied.count, 2, "The older read replaced the newer one")
        XCTAssertEqual(output.applied.last, filtered.chainId)
    }

    private func makeInteractor(
        chains: ScriptedRepository<ChainModel>,
        filter: ChainModel.Id,
        eventCenter: EventCenterProtocol
    ) -> WalletMainContainerInteractor {
        WalletMainContainerInteractor(
            accountRepository: AnyDataProviderRepository(ScriptedRepository<MetaAccountModel>([])),
            chainRepository: AnyDataProviderRepository(chains),
            wallet: AccountGenerator.generateMetaAccount().replacingNetworkManagmentFilter(filter),
            operationQueue: OperationQueue(),
            eventCenter: eventCenter,
            deprecatedAccountsCheckService: NoDeprecations(),
            applicationHandler: ApplicationHandler(),
            walletConnectService: InertWalletConnect(),
            featureToggleService: NoFeatureToggles(),
            walletRecordsInspector: NoWalletRecords(),
            walletRecordsNoticeTracker: NoNotices()
        )
    }

    /// Records the filter the presenter applies to each delivery.
    private final class RecordingOutput: WalletMainContainerInteractorOutput {
        private(set) var applied: [String] = []
        private(set) var allOnMain = true

        func wait(forSelections count: Int) -> Bool {
            let deadline = Date(timeIntervalSinceNow: 5)
            while applied.count < count {
                guard Date() < deadline else { return false }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            return true
        }

        func didReceiveSelected(tuple: (select: NetworkManagmentFilter, chains: [ChainModel])) {
            allOnMain = allOnMain && Thread.isMainThread
            applied.append(NetworkManagmentFilter.offered(tuple.select, chains: tuple.chains).identifier)
        }

        func didReceiveAccount(_: MetaAccountModel) {}
        func didReceiveError(_: Error) {}
        func didReceiveControllerAccountIssue(issue _: ControllerAccountIssue, hasStashItem _: Bool) {}
        func didReceiveStashAccountIssue(address _: String) {}
        func didReceiveNftAvailability(isNftAvailable _: Bool) {}
        func didReceiveStoredWalletRecordsNotices(_: [StoredWalletRecordsNotice]) {}
    }

    /// Hands out `models` as they are when each fetch runs; a held fetch returns them only once released.
    private final class ScriptedRepository<T: RobinHood.Identifiable>: DataProviderRepositoryProtocol {
        typealias Model = T

        private let lock = NSLock()
        private var stored: [T]
        private var hold: DispatchSemaphore?
        private var afterHeldDelivery: (() -> Void)?
        private let held = DispatchSemaphore(value: 0)

        func holdNextFetch(until release: DispatchSemaphore, afterDelivery: @escaping () -> Void) {
            lock.lock()
            hold = release
            afterHeldDelivery = afterDelivery
            lock.unlock()
        }

        /// Whether a held fetch has read the models and is waiting, within 5 s. Spins the main run loop meanwhile:
        /// the event that starts the fetch is delivered on main.
        func waitForHeldFetch() -> Bool {
            let deadline = Date(timeIntervalSinceNow: 5)
            while held.wait(timeout: .now()) != .success {
                guard Date() < deadline else { return false }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            return true
        }

        var models: [T] {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }

        init(_ models: [T]) {
            stored = models
        }

        func fetchOperation(by _: @escaping () throws -> [String], options _: RepositoryFetchOptions) -> BaseOperation<[T]> {
            ClosureOperation { [] }
        }

        func fetchOperation(by _: @escaping () throws -> String, options _: RepositoryFetchOptions) -> BaseOperation<T?> {
            ClosureOperation { nil }
        }

        func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[T]> {
            // Capture the held read and its acknowledgement together when the operation is created.
            lock.lock()
            let release = hold
            let acknowledgement = afterHeldDelivery
            hold = nil
            afterHeldDelivery = nil
            lock.unlock()
            return DeliveryAcknowledgedOperation(afterDelivery: acknowledgement) { [weak self] in
                guard let self else { return [] }
                let models = self.models
                if let release {
                    self.held.signal()
                    _ = release.wait(timeout: .now() + 10)
                }
                return models
            }
        }

        func fetchOperation(by _: RepositorySliceRequest, options _: RepositoryFetchOptions) -> BaseOperation<[T]> {
            ClosureOperation { [] }
        }

        func saveOperation(
            _: @escaping () throws -> [T],
            _: @escaping () throws -> [String]
        ) -> BaseOperation<Void> {
            ClosureOperation { () }
        }

        func saveBatchOperation(
            _: @escaping () throws -> [T],
            _: @escaping () throws -> [String]
        ) -> BaseOperation<Void> {
            ClosureOperation { () }
        }

        func replaceOperation(_: @escaping () throws -> [T]) -> BaseOperation<Void> {
            ClosureOperation { () }
        }

        func fetchCountOperation() -> BaseOperation<Int> {
            ClosureOperation { 0 }
        }

        func deleteAllOperation() -> BaseOperation<Void> {
            ClosureOperation { () }
        }
    }

    private final class NoDeprecations: DeprecatedControllerStashAccountCheckServiceProtocol {
        func checkAccountDeprecations(wallet _: MetaAccountModel) async throws -> DeprecatedAccountIssue? { nil }
        func checkStashItems() async throws -> [StashItem] { [] }
    }

    private final class NoFeatureToggles: FeatureToggleProviderProtocol {
        func fetchConfigOperation() -> BaseOperation<FeatureToggleConfig> {
            ClosureOperation { throw BaseOperationError.unexpectedDependentResult }
        }
    }

    private final class NoWalletRecords: StoredWalletRecordsInspecting {
        func fetchReportOperation() -> BaseOperation<StoredWalletRecordsReport> {
            ClosureOperation { throw BaseOperationError.unexpectedDependentResult }
        }

        func selectChainAccountOperation(
            _: ChainAccountSelectionUpdate,
            walletId _: MetaAccountId
        ) -> BaseOperation<MetaAccountModel> {
            ClosureOperation { throw BaseOperationError.unexpectedDependentResult }
        }
    }

    private final class NoNotices: StoredWalletRecordsNoticeTracking {
        func pendingNotices(for _: StoredWalletRecordsReport) -> [StoredWalletRecordsNotice] { [] }
        func acknowledgeRecordsNotShown(in _: StoredWalletRecordsReport) {}
        func acknowledgeStoredChainAccounts(in _: StoredWalletRecordsReport) {}
        func acknowledgeStoredChainAccounts(of _: MetaAccountId, in _: StoredWalletRecordsReport) {}
    }

    private final class InertWalletConnect: WalletConnectService {
        func setup() {}
        func throttle() {}
        func set(listener _: WalletConnectServiceDelegate) {}
        func connect(uri _: String) async throws {}
        func disconnect(topic _: String) async throws {}
        func getSessions() -> [Session] { [] }
        func legacySessionsNeedingReconnect() -> [WalletConnectLegacySession] { [] }
        func submit(proposalDecision _: WalletConnectProposalDecision) async throws {}
        func submit(signDecision _: WalletConnectSignDecision) async throws {}
    }
}

/// Acknowledge after the consumer's completion enqueues its main-thread delivery. The acknowledgement is
/// enqueued on the same queue afterwards, so a completed expectation proves the old delivery was processed.
private final class DeliveryAcknowledgedOperation<T>: BaseOperation<T> {
    private let body: () throws -> T
    private let afterDelivery: (() -> Void)?

    init(afterDelivery: (() -> Void)?, body: @escaping () throws -> T) {
        self.afterDelivery = afterDelivery
        self.body = body
        super.init()
    }

    override var completionBlock: (() -> Void)? {
        get { super.completionBlock }
        set {
            let acknowledgement = afterDelivery
            super.completionBlock = {
                newValue?()
                if let acknowledgement { DispatchQueue.main.async(execute: acknowledgement) }
            }
        }
    }

    override func main() {
        super.main()
        guard !isCancelled, result == nil else { return }
        result = Result { try body() }
    }
}
