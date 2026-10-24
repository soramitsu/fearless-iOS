//import XCTest
//@testable import fearless
//import SoraKeystore
//import Cuckoo
//import RobinHood
//import IrohaCrypto
//import SoraFoundation
//import BigInt
//
//class StakingMainTests: XCTestCase {
//    func testNominatorStateSetup() throws {
//        // given
//
//        let substrateStorageFacade = SubstrateStorageTestFacade()
//        let userStorageFacade = UserDataStorageTestFacade()
//        let selectedMetaAccount = AccountGenerator.generateMetaAccount()
//        let selectedChain = ChainModelGenerator.generateChain(
//            generatingAssets: 2,
//            addressPrefix: 42,
//            assetPresicion: 12,
//            hasStaking: true
//        )
//
//        let walletSettings = SelectedWalletSettings(
//            storageFacade: userStorageFacade,
//            operationQueue: OperationQueue()
//        )
//
//        walletSettings.save(value: selectedMetaAccount)
//
//        let stakingSettings = StakingAssetSettings(
//            storageFacade: substrateStorageFacade,
//            settings: InMemorySettingsManager(),
//            operationQueue: OperationQueue()
//        )
//
//        let selectedChainAsset = SSFModels.ChainAsset(chain: selectedChain, asset: selectedChain.assets.first!)
//        stakingSettings.save(value: selectedChainAsset)
//
//        let operationManager = OperationManager()
//
//        let eventCenter = MockEventCenterProtocol().applyingDefaultStub()
//
//        let view = MockStakingMainViewProtocol()
//        let wireframe = MockStakingMainWireframeProtocol()
//
//        let calculatorService = RewardCalculatorServiceStub(engine: WestendStub.rewardCalculator)
//        let eraValidatorService = EraValidatorServiceStub.westendStub()
//
//        let viewModelFacade = StakingViewModelFacade()
//        let analyticsRewardsViewModelFactoryBuilder: AnalyticsRewardsViewModelFactoryBuilder = { chainAsset, balance in
//            AnalyticsRewardsViewModelFactory(
//                assetInfo: chainAsset.assetDisplayInfo,
//                balanceViewModelFactory: balance,
//                calendar: .init(identifier: .gregorian)
//            )
//        }
//        let stateViewModelFactory = StakingStateViewModelFactory(
//            analyticsRewardsViewModelFactoryBuilder: analyticsRewardsViewModelFactoryBuilder,
//            logger: Logger.shared
//        )
//
//        let networkViewModelFactory = NetworkInfoViewModelFactory()
//
//        let dataValidatingFactory = StakingDataValidatingFactory(presentable: wireframe)
//        let presenter = StakingMainPresenter(stateViewModelFactory: stateViewModelFactory,
//                                             networkInfoViewModelFactory: networkViewModelFactory,
//                                             viewModelFacade: viewModelFacade,
//                                             dataValidatingFactory: dataValidatingFactory,
//                                             logger: Logger.shared)
//
//        let eraInfoOperationFactory = MockNetworkStakingInfoOperationFactoryProtocol()
//
//        let accountProviderFactory = AccountProviderFactory(
//            storageFacade: UserDataStorageTestFacade(),
//            operationManager: operationManager
//        )
//
//        let eraCountdownOperationFactory = EraCountdownOperationFactoryStub(eraCountdown: .testStub)
//
//        let chainRegistry = MockChainRegistryProtocol().applyDefault(for: [selectedChain])
//
//        let accountResponse = selectedMetaAccount.fetch(for: selectedChain.accountRequest())!
//        let address = try accountResponse.accountId.toAddress(using: selectedChain.chainFormat)
//
//        let stakingLocalSubscriptionFactory = StakingLocalSubscriptionFactoryStub(
//            minNominatorBond: 0,
//            counterForNominators: 10,
//            maxNominatorsCount: 100,
//            nomination: Nomination(targets: [Data(repeating: 0, count: 32)], submittedIn: 10),
//            validatorPrefs: nil,
//            ledgerInfo: StakingLedger(
//                stash: accountResponse.accountId,
//                total: BigUInt(1e+12),
//                active: BigUInt(1e+12),
//                unlocking: [],
//                claimedRewards: []
//            ),
//            activeEra: ActiveEraInfo(index: 15),
//            currentEra: 15,
//            payee: RewardDestinationArg.staked,
//            totalReward: nil,
//            stashItem: StashItem(stash: address, controller: address),
//            storageFacade: substrateStorageFacade
//        )
//
//        let rewardAnalyticsProviderFactory = StakingAnalyticsLocalSubscriptionFactoryStub(
//            weaklyAnalytics: []
//        )
//
//        let sharedState = StakingSharedState(
//            settings: stakingSettings,
//            eraValidatorService: eraValidatorService,
//            rewardCalculationService: calculatorService,
//            stakingLocalSubscriptionFactory: stakingLocalSubscriptionFactory,
//            stakingAnalyticsLocalSubscriptionFactory: rewardAnalyticsProviderFactory
//        )
//
//        let stakingServiceFactory = MockStakingServiceFactoryProtocol().apply(
//            eraValidatorService: eraValidatorService,
//            rewardCalculatorService: calculatorService
//        )
//
//        let walletLocalSubscriptionService = WalletLocalSubscriptionFactoryStub(
//            balance: BigUInt(1e+18)
//        )
//
//        let interactor = StakingMainInteractor(
//            selectedWalletSettings: walletSettings,
//            sharedState: sharedState,
//            chainRegistry: chainRegistry,
//            stakingRemoteSubscriptionService: MockStakingRemoteSubscriptionServiceProtocol().applyDefault(),
//            stakingAccountUpdatingService: MockStakingAccountUpdatingServiceProtocol().applyDefault(),
//            walletLocalSubscriptionFactory: walletLocalSubscriptionService,
//            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
//            stakingServiceFactory: stakingServiceFactory,
//            accountProviderFactory: accountProviderFactory,
//            eventCenter: eventCenter,
//            operationManager: operationManager,
//            eraInfoOperationFactory: eraInfoOperationFactory,
//            applicationHandler: ApplicationHandler(),
//            eraCountdownOperationFactory: eraCountdownOperationFactory,
//            commonSettings: InMemorySettingsManager()
//        )
//
//        presenter.view = view
//        presenter.wireframe = wireframe
//        presenter.interactor = interactor
//        interactor.presenter = presenter
//        dataValidatingFactory.view = view
//
//        // when
//
//        let accountExpectation = XCTestExpectation()
//        let nominatorStateExpectation = XCTestExpectation()
//        let networkStakingInfoExpectation = XCTestExpectation()
//        let networkStakingInfoExpandedExpectation = XCTestExpectation()
//
//        stub(eraInfoOperationFactory) { stub in
//            when(stub).networkStakingOperation(for: any(), runtimeService: any()).then { _ in
//                CompoundOperationWrapper.createWithResult(
//                    NetworkStakingInfo(
//                        totalStake: BigUInt.zero,
//                        minStakeAmongActiveNominators: BigUInt.zero,
//                        minimalBalance: BigUInt.zero,
//                        activeNominatorsCount: 0,
//                        lockUpPeriod: 0,
//                        stakingDuration: StakingDuration(
//                            session: 60,
//                            era: 120,
//                            unlocking: 180
//                        )
//                    )
//                )
//            }
//        }
//
//        stub(view) { stub in
//            stub.didReceive(viewModel: any()).then { viewModel in
//                if viewModel.balanceViewModel != nil {
//                    accountExpectation.fulfill()
//                }
//            }
//
//            stub.didRecieveNetworkStakingInfo(viewModel: any()).then { _ in
//                networkStakingInfoExpectation.fulfill()
//            }
//
//            stub.didReceiveStakingState(viewModel: any()).then { state in
//                if case let .nominator(_, _, analyticsViewModel) = state, analyticsViewModel != nil {
//                    nominatorStateExpectation.fulfill()
//                }
//            }
//            stub.expandNetworkInfoView(any()).then { _ in
//                networkStakingInfoExpandedExpectation.fulfill()
//            }
//        }
//
//        presenter.setup()
//
//        // then
//
//        let expectations = [
//            accountExpectation,
//            nominatorStateExpectation,
//            networkStakingInfoExpectation,
//            networkStakingInfoExpandedExpectation
//        ]
//
//        wait(for: expectations, timeout: 5)
//    }
//
//    func testManageStakingBalanceAction() {
//        // given
//
//        let options: [StakingManageOption] = [
//            .stakingBalance,
//            .pendingRewards,
//            .changeValidators(count: 16)
//        ]
//
//        let wireframe = MockStakingMainWireframeProtocol()
//
//        let showStakingBalanceExpectation = XCTestExpectation()
//        stub(wireframe) { stub in
//            when(stub).showStakingBalance(from: any()).then { _ in
//                showStakingBalanceExpectation.fulfill()
//            }
//        }
//
//        // when
//
//        let presenter = performStakingManageTestSetup(for: wireframe)
//
//        presenter.modalPickerDidSelectModelAtIndex(0, context: options as NSArray)
//
//        // then
//        wait(for: [showStakingBalanceExpectation], timeout: Constants.defaultExpectationDuration)
//    }
//
//    func testManageStakingValidatorsAction() {
//        // given
//
//        let options: [StakingManageOption] = [
//            .stakingBalance,
//            .pendingRewards,
//            .changeValidators(count: 16)
//        ]
//
//        let wireframe = MockStakingMainWireframeProtocol()
//
//        let showValidatorsExpectation = XCTestExpectation()
//        stub(wireframe) { stub in
//            when(stub).showNominatorValidators(from: any()).then { _ in
//                showValidatorsExpectation.fulfill()
//            }
//        }
//
//        // when
//
//        let presenter = performStakingManageTestSetup(for: wireframe)
//
//        presenter.modalPickerDidSelectModelAtIndex(2, context: options as NSArray)
//
//        // then
//        wait(for: [showValidatorsExpectation], timeout: Constants.defaultExpectationDuration)
//    }
//
//    private func performStakingManageTestSetup(
//        for wireframe: StakingMainWireframeProtocol
//    ) -> StakingMainPresenter {
//        let interactor = StakingMainInteractorInputProtocolStub()
//
//        let viewModelFacade = StakingViewModelFacade()
//        let analyticsRewardsViewModelFactoryBuilder: AnalyticsRewardsViewModelFactoryBuilder = { chainAsset, balance in
//            AnalyticsRewardsViewModelFactory(
//                assetInfo: chainAsset.assetDisplayInfo,
//                balanceViewModelFactory: balance,
//                calendar: .init(identifier: .gregorian)
//            )
//        }
//        let stateViewModelFactory = StakingStateViewModelFactory(
//            analyticsRewardsViewModelFactoryBuilder: analyticsRewardsViewModelFactoryBuilder,
//            logger: nil
//        )
//
//        let networkViewModelFactory = NetworkInfoViewModelFactory()
//
//        let dataValidatingFactory = StakingDataValidatingFactory(presentable: wireframe)
//
//        let presenter = StakingMainPresenter(
//            stateViewModelFactory: stateViewModelFactory,
//            networkInfoViewModelFactory: networkViewModelFactory,
//            viewModelFacade: viewModelFacade,
//            dataValidatingFactory: dataValidatingFactory,
//            logger: nil
//        )
//
//        presenter.wireframe = wireframe
//        presenter.interactor = interactor
//
//        let selectedChain = ChainModelGenerator.generateChain(
//            generatingAssets: 2,
//            addressPrefix: 42,
//            assetPresicion: 12,
//            hasStaking: true
//        )
//
//        let selectedChainAsset = SSFModels.ChainAsset(chain: selectedChain, asset: selectedChain.assets.first!)
//
//        presenter.didReceive(newChainAsset: selectedChainAsset)
//        presenter.didReceive(stashItem: StashItem(stash: WestendStub.address, controller: WestendStub.address))
//        presenter.didReceive(ledgerInfo: WestendStub.ledgerInfo.item)
//        presenter.didReceive(nomination: WestendStub.nomination.item)
//
//        return presenter
//    }
//}

import RobinHood
import SSFModels
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import SSFStorageQueryKit
import SSFUtils
import UIKit
import XCTest
@testable import fearless

/// A staking service answers every request: with what it loaded, with why it could not load it, or because it
/// stopped. A request it left waiting would leave the operation awaiting it unfinished for good.
final class StakingServiceStopTests: XCTestCase {
    private enum PublicTestError: Error, Equatable {
        case nodeUnavailable
    }

    func testARequestWaitingForTheEraSnapshotIsAnsweredWhenTheServiceStops() throws {
        let service = makeEraService()
        service.setup()

        // Held as waiting before the stop, so only the stop can answer it.
        let error = try failure(of: service.fetchInfoOperation(), registeredWhen: { service.waitingRequestCount == 1 }) {
            service.throttle()
        }

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestToAStoppedEraServiceIsAnsweredAtOnce() throws {
        let service = makeEraService()
        service.setup()
        service.throttle()

        let error = try failure(of: service.fetchInfoOperation())

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestWaitingForTheEraSnapshotIsAnsweredWhenItsLoadFails() throws {
        let facade = SubstrateStorageTestFacade()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        // An active era is stored, but without a runtime it cannot be decoded: the load fails. It is read only
        // once the request waits, the provider's queue being held until then.
        try storeActiveEra(of: chain, in: facade)
        let providerQueue = OperationQueue()
        providerQueue.isSuspended = true
        let service = makeEraService(chain: chain, facade: facade, providerQueue: providerQueue)
        service.setup()

        let error = try failure(of: service.fetchInfoOperation(), registeredWhen: { service.waitingRequestCount == 1 }) {
            providerQueue.isSuspended = false
        }

        XCTAssertTrue(isRuntimeUnavailable(error), "Answered with \(String(describing: error))")
    }

    func testEveryRequestToAnEraServiceWhoseLoadFailedIsAnswered() throws {
        let facade = SubstrateStorageTestFacade()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        try storeActiveEra(of: chain, in: facade)
        let service = makeEraService(chain: chain, facade: facade)
        service.setup()

        // The first request learns of the failure, waiting or not; the second is surely made after it.
        let first = try failure(of: service.fetchInfoOperation())
        let second = try failure(of: service.fetchInfoOperation())

        XCTAssertTrue(isRuntimeUnavailable(first), "Answered with \(String(describing: first))")
        XCTAssertTrue(isRuntimeUnavailable(second), "Answered with \(String(describing: second))")
    }

    func testAnEraReadAbandonedByARestartDoesNotAnswerTheRestartedService() throws {
        // Reads run only when the test lets the provider's queue go. The first start's read is abandoned by the
        // stop, and its provider then reports that read as failed, to the first start's subscription.
        let providerQueue = OperationQueue()
        providerQueue.isSuspended = true
        let service = makeEraService(providerQueue: providerQueue)
        service.setup()
        XCTAssertTrue(waitUntil { providerQueue.operationCount == 1 }, "The first start never read the active era")
        service.throttle()
        service.setup()

        let operation = service.fetchInfoOperation()
        // A semaphore, so that "not answered yet" and "answered" can both be waited for.
        let answered = DispatchSemaphore(value: 0)
        operation.completionBlock = { answered.signal() }
        OperationQueue().addOperation(operation)
        XCTAssertTrue(waitUntil { service.waitingRequestCount == 1 }, "The request never reached the service")

        providerQueue.isSuspended = false

        XCTAssertEqual(answered.wait(timeout: .now() + 0.5), .timedOut, "The abandoned read answered it")
        service.throttle()
        XCTAssertEqual(answered.wait(timeout: .now() + 10), .success, "The request was never answered")
        guard case let .failure(error)? = operation.result else {
            return XCTFail("Answered with \(String(describing: operation.result))")
        }
        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestWaitingForTheTotalIssuanceIsAnsweredWhenTheCalculatorStops() throws {
        let facade = SubstrateStorageTestFacade()
        let calculator = InflationRewardCalculatorService(
            chainAsset: makeChainAsset(),
            assetPrecision: 12,
            eraValidatorsService: makeEraService(),
            operationManager: OperationManager(),
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: OperationManager()),
            chainRegistry: ChainRegistryProtocolStub(),
            stakingDurationFactory: StakingDurationOperationFactory(),
            storageFacade: facade
        )
        // No total issuance is stored, so nothing is decoded: the request waits.
        calculator.setup()

        let error = try failure(of: calculator.fetchCalculatorOperation(), registeredWhen: { calculator.waitingRequestCount == 1 }) {
            calculator.throttle()
        }

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestToPortionWhoseValidatorRewardsCouldNotBeReadIsAnswered() throws {
        let facade = SubstrateStorageTestFacade()
        let calculator = PortionRewardCalculatorService(
            chainAsset: makeChainAsset(),
            assetPrecision: 12,
            eraValidatorsService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 1, validators: [])),
            operationManager: OperationManager(),
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: OperationManager()),
            chainRegistry: ChainRegistryProtocolStub(),
            stakingDurationFactory: StakingDurationOperationFactory(),
            storageFacade: facade,
            storageRequestFactory: fearless.StorageRequestFactory(
                remoteFactory: StorageKeyFactory(),
                operationManager: OperationManager()
            )
        )
        // Without a runtime the validator rewards are never read: the load fails as setup starts it, before
        // the request is made.
        calculator.setup()

        let error = try failure(of: calculator.fetchCalculatorOperation())

        XCTAssertTrue(isRuntimeUnavailable(error), "Answered with \(String(describing: error))")
    }

    func testEveryRequestToReefAfterItsEraTablesCouldNotBeReadIsAnswered() throws {
        let tables = ControlledEraTables()
        // Every read fails as soon as it is made.
        tables.release(batch: 1, with: .failure(PublicTestError.nodeUnavailable))
        let calculator = makeReefCalculator(tables: tables)
        calculator.setup()

        // The first request learns of the failure, waiting or not; the second is surely made after it.
        let first = try failure(of: calculator.fetchCalculatorOperation())
        let second = try failure(of: calculator.fetchCalculatorOperation())

        XCTAssertEqual(first as? PublicTestError, .nodeUnavailable)
        XCTAssertEqual(second as? PublicTestError, .nodeUnavailable)
    }

    func testARequestWaitingForReefsEraTablesIsAnsweredWhenTheyCannotBeRead() throws {
        let tables = ControlledEraTables()
        let calculator = makeReefCalculator(tables: tables)
        calculator.setup()

        let error = try failure(of: calculator.fetchCalculatorOperation(), registeredWhen: { calculator.waitingRequestCount == 1 }) {
            tables.release(batch: 1, with: .failure(PublicTestError.nodeUnavailable))
        }

        XCTAssertEqual(error as? PublicTestError, .nodeUnavailable)
    }

    func testAReadReefStartedBeforeARestartDoesNotAnswerTheRestartedService() throws {
        let tables = ControlledEraTables()
        let calculator = makeReefCalculator(tables: tables)
        calculator.setup()
        XCTAssertTrue(waitUntil { tables.readCount == 3 }, "The first start never read the era tables")
        calculator.throttle()
        tables.batch = 2
        calculator.setup()
        XCTAssertTrue(waitUntil { tables.readCount == 6 }, "The restart never read the era tables")

        let operation = calculator.fetchCalculatorOperation()
        // A semaphore, so that "not answered yet" and "answered" can both be waited for.
        let answered = DispatchSemaphore(value: 0)
        operation.completionBlock = { answered.signal() }
        OperationQueue().addOperation(operation)
        XCTAssertTrue(waitUntil { calculator.waitingRequestCount == 1 }, "The request never reached the service")

        // The read the stop abandoned fails now: that failure belongs to the earlier start.
        tables.release(batch: 1, with: .failure(PublicTestError.nodeUnavailable))
        XCTAssertEqual(answered.wait(timeout: .now() + 0.5), .timedOut, "The earlier start's failure answered it")
        XCTAssertEqual(calculator.waitingRequestCount, 1)

        tables.release(batch: 2, with: .nothingStored)

        XCTAssertEqual(answered.wait(timeout: .now() + 10), .success, "The request was never answered")
        guard case .success? = operation.result else {
            return XCTFail("Answered with \(String(describing: operation.result))")
        }
    }

    private func makeChainAsset() -> ChainAsset {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let asset = ChainModelGenerator.generateAssetWithId("public-test-asset", symbol: "TOK", assetPresicion: 12)
        return ChainModelGenerator.generateChainAsset(asset, chain: chain)
    }

    private func makeReefCalculator(tables: ControlledEraTables) -> ReefRewardCalculatorService {
        ReefRewardCalculatorService(
            chainAsset: makeChainAsset(),
            eraValidatorsService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 1, validators: [])),
            operationManager: OperationManager(),
            chainRegistry: ChainRegistryProtocolStub(),
            storageRequestPerformer: tables
        )
    }

    /// No runtime: the active era is never decoded, so no snapshot ever arrives.
    private func makeEraService(
        chain: ChainModel = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0),
        facade: SubstrateStorageTestFacade = SubstrateStorageTestFacade(),
        providerQueue: OperationQueue = OperationQueue()
    ) -> EraValidatorService {
        EraValidatorService(
            chain: chain,
            storageFacade: facade,
            providerFactory: SubstrateDataProviderFactory(
                facade: facade,
                operationManager: OperationManager(operationQueue: providerQueue)
            ),
            operationManager: OperationManager(),
            eventCenter: EventCenter(),
            chainRegistry: ChainRegistryProtocolStub()
        )
    }

    private func storeActiveEra(of chain: ChainModel, in facade: SubstrateStorageTestFacade) throws {
        let key = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: chain.chainId)
        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            facade.createRepository()
        let save = repository.saveOperation({ [ChainStorageItem(identifier: key, data: Data([0x01, 0x02]))] }, { [] })
        OperationQueue().addOperations([save], waitUntilFinished: true)
        // Read directly: with SSFUtils imported, extractNoCancellableResultData() is ambiguous here.
        if case let .failure(error)? = save.result {
            throw error
        }
    }

    private func isRuntimeUnavailable(_ error: Error?) -> Bool {
        if case .runtimeMetadaUnavailable? = error as? ChainRegistryError {
            return true
        }

        return false
    }

    /// Starts `operation`; once `isRegistered` holds (the service keeps it as a waiting request), runs
    /// `meanwhile`; then returns the error the operation finished with.
    private func failure<T>(
        of operation: BaseOperation<T>,
        registeredWhen isRegistered: (() -> Bool)? = nil,
        meanwhile: () -> Void = {}
    ) throws -> Error? {
        let finished = XCTestExpectation(description: "answered")
        operation.completionBlock = { finished.fulfill() }
        OperationQueue().addOperation(operation)

        if let isRegistered {
            XCTAssertTrue(waitUntil(isRegistered), "The request never reached the service")
        }
        meanwhile()

        XCTAssertEqual(XCTWaiter().wait(for: [finished], timeout: 10), .completed, "The request was never answered")
        switch operation.result {
        case let .failure(error):
            return error
        case .success:
            XCTFail("The service had nothing to answer with")
            return nil
        case .none:
            XCTFail("The operation finished without a result")
            return nil
        }
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() {
            guard Date() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }
}

/// Reef's era tables as a test reads them: each read waits until the test releases its batch, then fails or finds
/// nothing stored. Reads join the batch current when they are made.
private final class ControlledEraTables: SSFStorageQueryKit.StorageRequestPerformer {
    enum Outcome {
        case nothingStored
        case failure(Error)
    }

    private let lock = NSLock()
    private var currentBatch = 1
    private var reads = 0
    private var released: [Int: Outcome] = [:]
    private var waiting: [(batch: Int, continuation: CheckedContinuation<Void, Error>)] = []

    var batch: Int {
        get { locked { currentBatch } }
        set { locked { currentBatch = newValue } }
    }

    var readCount: Int {
        locked { reads }
    }

    func release(batch: Int, with outcome: Outcome) {
        let continuations: [CheckedContinuation<Void, Error>] = locked {
            released[batch] = outcome
            let ready = waiting.filter { $0.batch == batch }.map { $0.continuation }
            waiting.removeAll { $0.batch == batch }
            return ready
        }

        continuations.forEach { Self.resume($0, with: outcome) }
    }

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }

        return body()
    }

    private static func resume(_ continuation: CheckedContinuation<Void, Error>, with outcome: Outcome) {
        switch outcome {
        case .nothingStored:
            continuation.resume()
        case let .failure(error):
            continuation.resume(throwing: error)
        }
    }

    func performPrefix<K: Decodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.PrefixRequest,
        chain _: ChainModel
    ) async throws -> [K: T]? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let releasedOutcome: Outcome? = locked {
                reads += 1
                if let ready = released[currentBatch] {
                    return ready
                }
                waiting.append((batch: currentBatch, continuation: continuation))
                return nil
            }

            if let releasedOutcome {
                Self.resume(continuation, with: releasedOutcome)
            }
        }

        return [:]
    }

    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest,
        chain _: ChainModel
    ) async throws -> T? { nil }

    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<T>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func performMultiple<K: Decodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.MultipleRequest,
        chain _: ChainModel
    ) async throws -> [K: T]? { nil }

    func performMultiple<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.MultipleRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func performPrefix<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.PrefixRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func perform(
        _: [any MixStorageRequest],
        chain _: ChainModel
    ) async throws -> [MixStorageResponse] { [] }
}

/// A staking screen closed for a missing network takes with it the screens above it and the flows they opened,
/// never one they did not open (the lock screen's, say), and explains only where the stack is on screen. A
/// screen that moved on from a network it had to leave stays, and only what was opened for that network goes.
final class MissingStakingNetworkCloseTests: XCTestCase {
    private struct Closer: MissingStakingNetworkPresentable {}

    private final class Screen: UIViewController, ControllerBackedProtocol {}

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows = []
        super.tearDown()
    }

    func testTheFlowTheClosedScreenOpenedGoesWithIt() throws {
        let (navigation, root, stopped) = try hostedStack()
        let flow = UINavigationController(rootViewController: UIViewController())
        StakingModalFlows.present(flow, from: stopped, animated: false)
        settle()
        XCTAssertNotNil(flow.presentingViewController)

        Closer().presentMissingStakingNetwork(from: stopped, locale: Locale(identifier: "en"))

        XCTAssertEqual(navigation.viewControllers, [root])
        XCTAssertTrue(
            waitUntil { flow.presentingViewController == nil && navigation.presentedViewController is SheetAletViewController },
            "The flow stayed, or nothing explained why the screen closed"
        )
    }

    func testAFlowTheClosedScreenDidNotOpenStays() throws {
        let (navigation, root, stopped) = try hostedStack()
        let other = UIViewController()
        other.modalPresentationStyle = .overFullScreen
        root.present(other, animated: false)
        settle()

        Closer().presentMissingStakingNetwork(from: stopped, locale: Locale(identifier: "en"))

        XCTAssertTrue(waitUntil { navigation.viewControllers == [root] }, "The closed screen stayed")
        XCTAssertTrue(waitUntil { other.presentedViewController is SheetAletViewController }, "Nothing explained above it")
        XCTAssertNotNil(other.presentingViewController, "Only the closed screen's own flows are dismissed")
    }

    func testAFlowOfAnotherScreenIsNotTheClosedScreens() throws {
        let (navigation, _, stopped) = try hostedStack()
        let flow = UIViewController()
        StakingModalFlows.present(flow, from: navigation, animated: false)
        settle()

        XCTAssertNil(StakingModalFlows.lowestFlow(openedByAnyOf: [stopped], above: navigation))
        XCTAssertTrue(StakingModalFlows.lowestFlow(openedByAnyOf: [navigation], above: navigation) === flow)
    }

    func testAStackOutOfSightClosesWithoutAMessage() {
        let root = UIViewController()
        let stopped = Screen()
        let navigation = UINavigationController(rootViewController: root)
        navigation.pushViewController(stopped, animated: false)

        Closer().presentMissingStakingNetwork(from: stopped, locale: Locale(identifier: "en"))
        settle()

        XCTAssertEqual(navigation.viewControllers, [root])
        XCTAssertNil(navigation.presentedViewController)
    }

    func testAFlowOpenedFromAScreenAboveTheClosedOneGoesWithIt() throws {
        let (navigation, root, stopped) = try hostedStack()
        let balance = UIViewController()
        navigation.pushViewController(balance, animated: false)
        settle()
        let flow = UINavigationController(rootViewController: UIViewController())
        StakingModalFlows.present(flow, from: balance, animated: false)
        settle()

        Closer().presentMissingStakingNetwork(from: stopped, locale: Locale(identifier: "en"))

        XCTAssertEqual(navigation.viewControllers, [root])
        XCTAssertTrue(
            waitUntil { flow.presentingViewController == nil && navigation.presentedViewController is SheetAletViewController },
            "The balance screen's flow stayed, or nothing explained why the screen closed"
        )
    }

    func testAFlowOpenedFromAPageInsideAScreenAboveTheClosedOneGoesWithIt() throws {
        let (navigation, root, stopped) = try hostedStack()
        // The analytics screen presents from the page it shows, a child of the screen that was pushed.
        let container = UIViewController()
        let page = UIViewController()
        container.addChild(page)
        container.view.addSubview(page.view)
        page.didMove(toParent: container)
        navigation.pushViewController(container, animated: false)
        settle()
        let flow = UINavigationController(rootViewController: UIViewController())
        StakingModalFlows.present(flow, from: page, animated: false)
        settle()
        XCTAssertTrue(StakingModalFlows.lowestFlow(openedByAnyOf: [container], above: navigation) === flow)

        Closer().presentMissingStakingNetwork(from: stopped, locale: Locale(identifier: "en"))

        XCTAssertEqual(navigation.viewControllers, [root])
        XCTAssertTrue(
            waitUntil { flow.presentingViewController == nil && navigation.presentedViewController is SheetAletViewController },
            "The page's flow stayed, or nothing explained why the screen closed"
        )
    }

    func testLeavingANetworkKeepsTheScreenAndClosesWhatWasOpenedForIt() throws {
        let (navigation, root, shown) = try hostedStack()
        let balance = UIViewController()
        navigation.pushViewController(balance, animated: false)
        settle()
        let flow = UINavigationController(rootViewController: UIViewController())
        StakingModalFlows.present(flow, from: balance, animated: false)
        settle()

        Closer().presentLeftStakingNetwork(from: shown, locale: Locale(identifier: "en"))

        XCTAssertEqual(navigation.viewControllers, [root, shown])
        XCTAssertTrue(
            waitUntil { flow.presentingViewController == nil && navigation.presentedViewController is SheetAletViewController },
            "The flow opened for the network left stayed, or nothing explained why it closed"
        )
    }

    func testLeavingANetworkWithNothingOpenForItSaysNothing() throws {
        let (navigation, root, shown) = try hostedStack()

        Closer().presentLeftStakingNetwork(from: shown, locale: Locale(identifier: "en"))
        settle()

        XCTAssertEqual(navigation.viewControllers, [root, shown])
        XCTAssertNil(navigation.presentedViewController)
    }

    /// A navigation stack [root, stopped screen] on screen, in the host app's scene: only a window there gets
    /// UIKit's transition passes on every supported iOS version.
    private func hostedStack() throws -> (UINavigationController, UIViewController, Screen) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let root = UIViewController()
        let stopped = Screen()
        let navigation = UINavigationController(rootViewController: root)
        navigation.pushViewController(stopped, animated: false)

        let window = UIWindow(windowScene: scene)
        window.frame = UIScreen.main.bounds
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        windows.append(window)
        settle()

        return (navigation, root, stopped)
    }

    private func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return true
    }
}
