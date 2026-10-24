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
import UIKit
import XCTest
@testable import fearless

/// A staking service stopped before it has what a request waits for answers that request, instead of
/// leaving the operation awaiting it unfinished for good.
final class StakingServiceStopTests: XCTestCase {
    func testARequestWaitingForTheEraSnapshotIsAnsweredWhenTheServiceStops() throws {
        let service = makeEraService()
        service.setup()
        let operation = service.fetchInfoOperation()

        // Registered before or after the stop, the request is answered either way.
        let error = try answer(of: operation) { service.throttle() }

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestToAStoppedEraServiceIsAnsweredAtOnce() throws {
        let service = makeEraService()
        service.setup()
        service.throttle()

        let error = try answer(of: service.fetchInfoOperation()) {}

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    func testARequestWaitingForTheTotalIssuanceIsAnsweredWhenTheCalculatorStops() throws {
        let facade = SubstrateStorageTestFacade()
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let asset = ChainModelGenerator.generateAssetWithId("public-test-asset", symbol: "TOK", assetPresicion: 12)
        let calculator = InflationRewardCalculatorService(
            chainAsset: ChainModelGenerator.generateChainAsset(asset, chain: chain),
            assetPrecision: 12,
            eraValidatorsService: makeEraService(),
            operationManager: OperationManager(),
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: OperationManager()),
            chainRegistry: ChainRegistryProtocolStub(),
            stakingDurationFactory: StakingDurationOperationFactory(),
            storageFacade: facade
        )
        // Without a runtime the total issuance is never decoded: the request waits.
        calculator.setup()
        let operation = calculator.fetchCalculatorOperation()

        let error = try answer(of: operation) { calculator.throttle() }

        XCTAssertEqual(error as? StakingServiceError, .stopped)
    }

    private func makeEraService() -> EraValidatorService {
        let facade = SubstrateStorageTestFacade()
        // No runtime: the active era is never decoded, so no snapshot ever arrives.
        return EraValidatorService(
            chain: ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0),
            storageFacade: facade,
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: OperationManager()),
            operationManager: OperationManager(),
            eventCenter: EventCenter(),
            chainRegistry: ChainRegistryProtocolStub()
        )
    }

    /// Runs `operation`, then `meanwhile`, and returns the error the operation finished with.
    private func answer<T>(of operation: BaseOperation<T>, meanwhile: () -> Void) throws -> Error? {
        let finished = XCTestExpectation(description: "answered")
        operation.completionBlock = { finished.fulfill() }
        OperationQueue().addOperation(operation)

        meanwhile()

        XCTAssertEqual(XCTWaiter().wait(for: [finished], timeout: 10), .completed, "The request was never answered")
        switch operation.result {
        case let .failure(error):
            return error
        case .success:
            XCTFail("A stopped service had nothing to answer with")
            return nil
        case .none:
            XCTFail("The operation finished without a result")
            return nil
        }
    }
}

/// A staking screen closed for a missing network takes with it the flows it opened, never one it did not
/// open (the lock screen's, say), and explains only where the stack is on screen.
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
