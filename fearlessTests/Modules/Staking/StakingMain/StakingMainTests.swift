import RobinHood
import SSFModels
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import SSFStorageQueryKit
import SSFRuntimeCodingService
import SoraFoundation
import SoraKeystore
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
        let service = makeEraService()
        service.setup()
        let abandonedGeneration = service.syncQueue.sync { service.loadGeneration }
        service.throttle()
        service.setup()
        let operation = service.fetchInfoOperation()
        let answered = DispatchSemaphore(value: 0)
        operation.completionBlock = { answered.signal() }
        OperationQueue().addOperation(operation)
        XCTAssertTrue(waitUntil { service.waitingRequestCount == 1 })

        // These are the real fetcher's completion entry points, invoked before the assertion on its queue.
        service.syncQueue.sync {
            service.didFailLoad(PublicTestError.nodeUnavailable, generation: abandonedGeneration)
            service.didReceiveSnapshot(EraStakersInfo(activeEra: 99, validators: []), generation: abandonedGeneration)
        }
        XCTAssertEqual(service.waitingRequestCount, 1)
        XCTAssertNil(operation.result)
        service.throttle()
        XCTAssertEqual(answered.wait(timeout: .now() + 10), .success)
        guard case let .failure(error)? = operation.result else { return XCTFail("Expected stopped") }
        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testANewProviderValueRejectsThePreviousErasLateSnapshot() throws {
        let facade = SubstrateStorageTestFacade()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let logger = LoadFailureRecorder()
        try storeActiveEra(of: chain, in: facade)
        let service = makeEraService(chain: chain, facade: facade, logger: logger)
        service.setup()
        XCTAssertEqual(logger.failureReceived.wait(timeout: .now() + 10), .success)
        let firstAttempt = service.syncQueue.sync { service.loadGeneration }
        try storeActiveEra(of: chain, in: facade, data: Data([0x03, 0x04]))
        XCTAssertEqual(logger.failureReceived.wait(timeout: .now() + 10), .success)
        service.syncQueue.sync {
            service.didReceiveSnapshot(EraStakersInfo(activeEra: 99, validators: []), generation: firstAttempt)
        }
        let error = try failure(of: service.fetchInfoOperation())
        XCTAssertTrue(isRuntimeUnavailable(error), "The previous era supplied the current snapshot")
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
        let logger = LoadFailureRecorder()
        let calculator = makeReefCalculator(tables: tables, logger: logger)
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
        XCTAssertEqual(logger.failureReceived.wait(timeout: .now() + 10), .success, "The stale completion never arrived")
        // A synchronous queue read acknowledges processing past the log and the generation check.
        XCTAssertEqual(calculator.waitingRequestCount, 1)
        XCTAssertNil(operation.result)

        tables.release(batch: 2, with: .nothingStored)

        XCTAssertEqual(answered.wait(timeout: .now() + 10), .success, "The request was never answered")
        guard case .success? = operation.result else {
            return XCTFail("Answered with \(String(describing: operation.result))")
        }
    }

    func testAnOlderReefAttemptCannotFailANewerAttemptWithoutARestart() throws {
        let tables = ControlledEraTables()
        let logger = LoadFailureRecorder()
        let calculator = makeReefCalculator(tables: tables, logger: logger)
        calculator.setup()
        XCTAssertTrue(waitUntil { tables.readCount == 3 })
        tables.batch = 2
        calculator.setup()
        XCTAssertTrue(waitUntil { tables.readCount == 6 })
        let operation = calculator.fetchCalculatorOperation()
        let answered = expectation(description: "new attempt answers")
        operation.completionBlock = { answered.fulfill() }
        OperationQueue().addOperation(operation)
        XCTAssertTrue(waitUntil { calculator.waitingRequestCount == 1 })
        tables.release(batch: 1, with: .failure(PublicTestError.nodeUnavailable))
        XCTAssertEqual(logger.failureReceived.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(calculator.waitingRequestCount, 1)
        XCTAssertNil(operation.result)
        tables.release(batch: 2, with: .nothingStored)
        wait(for: [answered], timeout: 10)
        guard case .success? = operation.result else { return XCTFail("New attempt did not answer successfully") }
    }

    private func makeChainAsset() -> ChainAsset {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let asset = ChainModelGenerator.generateAssetWithId("public-test-asset", symbol: "TOK", assetPresicion: 12)
        return ChainModelGenerator.generateChainAsset(asset, chain: chain)
    }

    private func makeReefCalculator(tables: ControlledEraTables, logger: LoggerProtocol? = nil) -> ReefRewardCalculatorService {
        ReefRewardCalculatorService(
            chainAsset: makeChainAsset(),
            eraValidatorsService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 1, validators: [])),
            operationManager: OperationManager(),
            chainRegistry: ChainRegistryProtocolStub(),
            logger: logger,
            storageRequestPerformer: tables
        )
    }

    /// No runtime: the active era is never decoded, so no snapshot ever arrives.
    private func makeEraService(
        chain: ChainModel = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0),
        facade: SubstrateStorageTestFacade = SubstrateStorageTestFacade(),
        providerQueue: OperationQueue = OperationQueue(),
        logger: LoggerProtocol? = nil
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
            chainRegistry: ChainRegistryProtocolStub(),
            logger: logger
        )
    }

    private func storeActiveEra(
        of chain: ChainModel, in facade: SubstrateStorageTestFacade, data: Data = Data([0x01, 0x02])
    ) throws {
        let key = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: chain.chainId)
        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            facade.createRepository()
        let save = repository.saveOperation({ [ChainStorageItem(identifier: key, data: data)] }, { [] })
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

private final class LoadFailureRecorder: LoggerProtocol {
    let failureReceived = DispatchSemaphore(value: 0)
    func error(message _: String, file _: String, function _: String, line _: Int) { failureReceived.signal() }
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
    func customError(error _: Error, file _: String, function _: String, line _: Int) {}
}

final class SoraRewardLoadIsolationTests: XCTestCase {
    func testLateQuoteCannotOverwriteTheCurrentRateOrStartAnotherTableLoad() throws {
        let fixture = try Fixture()
        fixture.service.setup()
        XCTAssertTrue(waitUntil { fixture.operations.quoteCount == 1 })
        fixture.service.throttle()
        fixture.service.setup()
        XCTAssertTrue(waitUntil { fixture.operations.quoteCount == 2 })

        fixture.operations.finishQuote(at: 1, amount: "2000000000000000000")
        XCTAssertTrue(waitUntil { fixture.tables.readCount == 3 })
        fixture.tables.release(batch: 1, with: .nothingStored)
        let current = try calculator(from: fixture.service)
        XCTAssertEqual(current.rewardAssetRate, 2)

        fixture.operations.finishQuote(at: 0, amount: "3000000000000000000")
        // Drain the result collector, then the group notification it enqueues. Both execute on syncQueue.
        fixture.service.syncQueue.sync {}
        fixture.service.syncQueue.sync {}
        let mainDrained = expectation(description: "main completions processed")
        DispatchQueue.main.async { mainDrained.fulfill() }
        wait(for: [mainDrained], timeout: 5)
        XCTAssertEqual(fixture.tables.readCount, 3, "An abandoned quote started another load")
        XCTAssertEqual(try calculator(from: fixture.service).rewardAssetRate, 2)
    }

    func testEverySetupOwnsItsAssetFetchAndAnOldAssetCompletionIsIgnored() throws {
        let fixture = try Fixture(holdAssets: true)
        fixture.service.setup()
        XCTAssertTrue(waitUntil { fixture.assets.count == 1 })
        fixture.service.setup()
        XCTAssertTrue(waitUntil { fixture.assets.count == 2 })
        fixture.assets.complete(at: 1)
        XCTAssertTrue(waitUntil { fixture.operations.quoteCount == 1 })
        let acceptedOperations = fixture.operations.ordinaryEnqueueCount
        fixture.assets.complete(at: 0)
        fixture.service.syncQueue.sync {}
        XCTAssertEqual(fixture.operations.ordinaryEnqueueCount, acceptedOperations)
        XCTAssertEqual(fixture.operations.quoteCount, 1, "An abandoned asset completion continued the pipeline")
        fixture.operations.finishQuote(at: 0, amount: "2000000000000000000")
        XCTAssertTrue(waitUntil { fixture.tables.readCount == 3 })
        fixture.tables.release(batch: 1, with: .nothingStored)
        XCTAssertEqual(try calculator(from: fixture.service).rewardAssetRate, 2)
    }

    private func calculator(from service: SoraRewardCalculatorService) throws -> SoraRewardCalculatorEngine {
        let operation = service.fetchCalculatorOperation()
        let done = expectation(description: "calculator delivered")
        operation.completionBlock = { done.fulfill() }
        OperationQueue().addOperation(operation)
        wait(for: [done], timeout: 10)
        return try XCTUnwrap(try XCTUnwrap(operation.result).get() as? SoraRewardCalculatorEngine)
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    private final class Fixture {
        let operations = QuotesHeldOperationManager()
        let tables = ControlledEraTables()
        let assets: RewardAssetFetcher
        let service: SoraRewardCalculatorService

        init(holdAssets: Bool = false) throws {
            let json = """
            {"disabled":false,"chainId":"sora","name":"SORA Mainnet","addressPrefix":69,"nodes":[],"assets":[
              {"id":"0","name":"XOR","symbol":"XOR","precision":18,"currencyId":"xor","isUtility":true,"staking":"relaychain"},
              {"id":"1","name":"VAL","symbol":"VAL","precision":18,"currencyId":"val"}
            ]}
            """
            let chain = try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
            let staked = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first { $0.symbol == "XOR" }))
            let reward = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first { $0.symbol == "VAL" }))
            assets = RewardAssetFetcher(asset: reward, hold: holdAssets)
            let facade = SubstrateStorageTestFacade()
            let settings: CoreDataRepository<PolkaswapRemoteSettings, SSFAssetManagmentStorage.CDPolkaswapRemoteSettings> =
                facade.createRepository(filter: nil, sortDescriptors: [], mapper: AnyCoreDataMapper(PolkaswapSettingMapper()))
            let config = PolkaswapRemoteSettings(
                version: "test", availableDexIds: [PolkaswapDex(name: "test", code: 0, assetId: "xor")],
                availableSources: [], forceSmartIds: [], xstusdId: "xst"
            )
            let save = settings.saveOperation({ [config] }, { [] })
            OperationQueue().addOperations([save], waitUntilFinished: true)
            _ = try XCTUnwrap(save.result).get()
            let registry = RuntimePresentRegistry()
            let storage = fearless.StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: operations)
            service = SoraRewardCalculatorService(
                chainAsset: staked, assetPrecision: 18,
                eraValidatorsService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 1, validators: [])),
                operationManager: operations,
                providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: operations),
                chainRegistry: registry, stakingDurationFactory: ConstantDuration(), storageFacade: facade,
                polkaswapOperationFactory: PolkaswapOperationFactory(storageRequestFactory: storage, chainRegistry: registry, chainId: chain.chainId),
                chainAssetFetching: assets, settingsRepository: AnyDataProviderRepository(settings),
                storageRequestFactory: storage, storageRequestPerformer: tables
            )
        }
    }

    private final class RuntimePresentRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
        let runtime = InertRuntime()
        override func getRuntimeProvider(for _: ChainModel.Id) -> SSFRuntimeCodingService.RuntimeProviderProtocol? { runtime }
    }

    private final class InertRuntime: SSFRuntimeCodingService.RuntimeProviderProtocol {
        var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
        var snapshot: RuntimeSnapshot?
        func setup() {}
        func setupHot() {}
        func cleanup() {}
        func readySnapshot() async throws -> RuntimeSnapshot { throw StakingServiceError.stopped }
        func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { throw StakingServiceError.stopped }
        func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> { BaseOperation() }
    }

    private struct ConstantDuration: StakingDurationOperationFactoryProtocol {
        func createDurationOperation(from _: RuntimeCodingServiceProtocol) -> CompoundOperationWrapper<StakingDuration> {
            CompoundOperationWrapper(targetOperation: ClosureOperation { StakingDuration(session: 60, era: 600, unlocking: 1200) })
        }
    }
}

/// Quote operations are deliberately completed out of order; all other operations execute normally.
private final class QuotesHeldOperationManager: OperationManagerProtocol {
    private let lock = NSLock()
    private let manager = OperationManager()
    private var quotes: [JSONRPCOperation<[PolkaswapJSON], SwapValues>] = []
    private var ordinaryEnqueues = 0
    var ordinaryEnqueueCount: Int { lock.lock(); defer { lock.unlock() }; return ordinaryEnqueues }
    var quoteCount: Int { lock.lock(); defer { lock.unlock() }; return quotes.count }

    func enqueue(operations: [Operation], in mode: OperationMode) {
        if case .blockAfter = mode {
            lock.lock()
            quotes.append(contentsOf: operations.compactMap { $0 as? JSONRPCOperation<[PolkaswapJSON], SwapValues> })
            lock.unlock()
        } else {
            lock.lock(); ordinaryEnqueues += 1; lock.unlock()
            manager.enqueue(operations: operations, in: mode)
        }
    }

    func finishQuote(at index: Int, amount: String) {
        lock.lock(); let quote = quotes[index]; lock.unlock()
        quote.result = .success(SwapValues(dexId: nil, amount: amount, rewards: []))
        quote.completionBlock?()
    }
}

private final class RewardAssetFetcher: ChainAssetFetchingProtocol {
    private let lock = NSLock()
    private let asset: ChainAsset
    private let hold: Bool
    private var completions: [(Result<[ChainAsset], Error>?) -> Void] = []
    var count: Int { lock.lock(); defer { lock.unlock() }; return completions.count }
    init(asset: ChainAsset, hold: Bool) { self.asset = asset; self.hold = hold }
    func complete(at index: Int) {
        lock.lock(); let completion = completions[index]; lock.unlock()
        completion(.success([asset]))
    }
    func fetch(
        shouldUseCache _: Bool, filters _: [ChainAssetsFetching.Filter],
        sortDescriptors _: [ChainAssetsFetching.SortDescriptor],
        completionBlock: @escaping (Result<[ChainAsset], Error>?) -> Void
    ) {
        lock.lock(); completions.append(completionBlock); lock.unlock()
        if !hold { completionBlock(.success([asset])) }
    }
    func fetchAwaitOperation(shouldUseCache _: Bool, filters _: [ChainAssetsFetching.Filter], sortDescriptors _: [ChainAssetsFetching.SortDescriptor]) -> BaseOperation<[ChainAsset]> {
        ClosureOperation { [self.asset] }
    }
    func fetchAwait(shouldUseCache _: Bool, filters _: [ChainAssetsFetching.Filter], sortDescriptors _: [ChainAssetsFetching.SortDescriptor]) async throws -> [ChainAsset] { [asset] }
}

final class StakingObserverRegistrationTests: XCTestCase {
    func testACompletedOldRegistrationCannotConsumeItsReplacementsEntry() throws {
        let json = """
        {"disabled":false,"chainId":"reef","name":"Reef","addressPrefix":42,"nodes":[],"assets":[
          {"id":"0","name":"Reef","symbol":"REEF","precision":18,"isUtility":true,"staking":"relaychain"}
        ]}
        """
        let chain = try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
        let chainAsset = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first))
        let facade = SubstrateStorageTestFacade()
        let userFacade = UserDataStorageTestFacade()
        let wallet = AccountGenerator.generateMetaAccount()
        let registry = ChainRegistryProtocolStub()
        let operations = HeldStashReads()
        let logger = LoadFailureRecorder()
        let local = RelaychainStakingLocalSubscriptionFactory(chainRegistry: registry, storageFacade: facade,
            operationManager: operations, logger: logger)
        let shared = StakingSharedState(
            settings: StakingAssetSettings(storageFacade: facade, settings: InMemorySettingsManager(),
                operationQueue: OperationQueue(), wallet: wallet),
            eraValidatorService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 1, validators: [])),
            rewardCalculationService: RewardCalculatorServiceStub(engine: WestendStub.rewardCalculator),
            relaychainStakingLocalSubscriptionFactory: local,
            stakingAnalyticsLocalSubscriptionFactory: ParachainAnalyticsLocalSubscriptionFactory(storageFacade: facade),
            parachainStakingLocalSubscriptionFactory: ParachainStakingLocalSubscriptionFactory(chainRegistry: registry,
                storageFacade: facade, operationManager: operations, logger: logger)
        )
        let storage = fearless.StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: operations)
        let interactor = StakingMainInteractor(
            selectedWalletSettings: SelectedWalletSettings(storageFacade: userFacade, operationQueue: OperationQueue()),
            sharedState: shared, chainRegistry: registry,
            stakingRemoteSubscriptionService: StakingRemoteSubscriptionServiceProtocolStub(),
            stakingAccountUpdatingService: StakingAccountUpdatingServiceProtocolStub(),
            accountInfoSubscriptionAdapter: InertAccountInfoAdapter(), stakingServiceFactory: StakingServiceFactoryProtocolStub(),
            accountProviderFactory: AccountProviderFactory(storageFacade: userFacade, operationManager: operations),
            eventCenter: EventCenter(), operationManager: operations, applicationHandler: ApplicationHandler(),
            eraCountdownOperationFactory: EraCountdownOperationFactory(storageRequestFactory: storage),
            commonSettings: InMemorySettingsManager(),
            collatorOperationFactory: ParachainCollatorOperationFactory(asset: chainAsset.asset, chain: chain,
                storageRequestFactory: storage, identityOperationFactory: IdentityOperationFactory(requestFactory: storage),
                subqueryOperationFactory: RewardOperationFactory.factory(chain: chain), chainRegistry: registry),
            chainAssetFetching: RewardAssetFetcher(asset: chainAsset, hold: false)
        )
        let output = StashOutput()
        interactor.presenter = output
        interactor.selectedChainAsset = chainAsset
        interactor.selectedAccount = wallet.fetch(for: chain.accountRequest())
        XCTAssertNotNil(interactor.selectedAccount)
        interactor.performStashControllerSubscription()
        XCTAssertTrue(waitUntil { operations.count == 1 })
        // Keep the same cached provider alive across removal and re-registration.
        let provider = try XCTUnwrap(interactor.stashControllerProvider)
        interactor.clearStashControllerSubscription()
        interactor.performStashControllerSubscription()
        XCTAssertTrue(waitUntil { operations.count == 2 })
        operations.prepareResult(at: 1)
        operations.complete(at: 0)
        operations.complete(at: 1)

        let barrier = NSObject()
        let processed = expectation(description: "provider and main delivery queues drained")
        provider.addObserver(barrier, deliverOn: .main, executing: { _ in processed.fulfill() },
            failing: { error in XCTFail("Barrier failed: \(error)"); processed.fulfill() },
            options: StreamableProviderObserverOptions.substrateSource())
        XCTAssertTrue(waitUntil { operations.count == 3 })
        operations.prepareResult(at: 2)
        operations.complete(at: 2)
        wait(for: [processed], timeout: 10)
        XCTAssertEqual(output.deliveries, 1)
        XCTAssertTrue(output.errors.isEmpty, "Obsolete registration damaged the current observer: \(output.errors)")
        provider.removeObserver(barrier)
        interactor.clearStashControllerSubscription()
        interactor.selectedChainAsset = nil
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    private final class StashOutput: StakingMainInteractorOutputProtocolStub, @unchecked Sendable {
        var deliveries = 0
        var errors: [Error] = []
        override func didReceive(stashItem _: StashItem?) { deliveries += 1 }
        override func didReceive(stashItemError error: Error) { errors.append(error) }
    }

    private final class HeldStashReads: OperationManagerProtocol {
        private let lock = NSLock()
        private var reads: [BaseOperation<[StashItem]>] = []
        var count: Int { lock.lock(); defer { lock.unlock() }; return reads.count }
        func enqueue(operations: [Operation], in _: OperationMode) {
            lock.lock()
            reads.append(contentsOf: operations.compactMap { $0 as? BaseOperation<[StashItem]> })
            lock.unlock()
        }
        func prepareResult(at index: Int) {
            lock.lock(); let operation = reads[index]; lock.unlock()
            operation.result = .success([])
        }
        func complete(at index: Int) {
            lock.lock(); let operation = reads[index]; lock.unlock()
            operation.completionBlock?()
        }
    }

    private final class InertAccountInfoAdapter: AccountInfoSubscriptionAdapterProtocol {
        func subscribe(chainAsset _: ChainAsset, accountId _: AccountId, handler _: AccountInfoSubscriptionAdapterHandler?,
                       deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool) {}
        func subscribe(chainsAssets _: [ChainAsset], handler _: AccountInfoSubscriptionAdapterHandler?,
                       deliveryOn _: DispatchQueue?, notifyJustWhenUpdated _: Bool) {}
        func reset() {}
        func unsubscribe(chainAsset _: ChainAsset) {}
        func update(wallet _: MetaAccountModel) {}
    }
}
