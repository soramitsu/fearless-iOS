import SoraFoundation
import SSFModels
import SSFPools
import SSFUtils
import XCTest
@testable import fearless

/// An operation whose answer was lost may have executed. The screen must say so, instead of "Extrinsic failed" over
/// an idle confirm button, and an operation the gate holds must say why it was not sent.
@MainActor
final class OperationUnknownOutcomeScreenTests: XCTestCase {
    private let lostHash = "0x" + String(repeating: "5a", count: 32)

    func testBondingMore() throws {
        let f = try BondMoreConfirmationPresentationFixture()
        f.ready()
        try check(
            confirm: f.presenter.confirm,
            fail: { f.presenter.didSubmitBonding(result: .failure($0)) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.failures.count }
        )
    }

    func testUnbonding() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        try check(
            confirm: f.presenter.confirm,
            fail: { f.presenter.didSubmitUnbonding(result: .failure($0)) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.failures }
        )
    }

    func testRebonding() throws {
        let f = try RebondConfirmationPresentationFixture()
        f.ready()
        try check(
            confirm: f.presenter.confirm,
            fail: { f.presenter.didSubmitRebonding(result: .failure($0)) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.failures }
        )
    }

    func testRedeeming() throws {
        let f = try RedeemConfirmationPresentationFixture()
        f.ready()
        try check(
            confirm: f.presenter.confirm,
            fail: { f.presenter.didSubmitRedeeming(result: .failure($0)) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.failures }
        )
    }

    func testClaimingRewards() throws {
        let f = try PayoutConfirmationPresentationFixture()
        f.ready()
        try check(
            confirm: f.presenter.proceed,
            fail: { f.presenter.didFailPayout(error: $0) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.errors.count }
        )
    }

    func testNominating() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        try check(
            confirm: f.presenter.proceed,
            fail: { f.presenter.didFailNomination(error: $0) },
            submissions: { f.input.submissions.count },
            sheets: { Self.sheets(f.view.presentedControllers) },
            failures: { f.router.errors.count + f.router.typedErrors.count }
        )
    }

    func testJoiningAPool() throws {
        let interactor = CovCPJJoinConfirmInteractorDouble()
        let router = CovCPJJoinConfirmRouterDouble()
        let view = CovCPJJoinConfirmViewDouble()
        let presenter = try OperationScreens.poolJoin(interactor: interactor, router: router)
        presenter.didLoad(view: view)

        try check(
            confirm: presenter.didTapConfirmButton,
            fail: { presenter.didReceive(extrinsicResult: .failure($0)) },
            submissions: { interactor.submitCount },
            sheets: { Self.sheets(router.sheetViewModels) },
            failures: { router.extrinsicFailedCount + router.presentedErrors.count }
        )
    }

    // These screens keep no submission state: the sheet covers them and closing it leaves them.

    func testCreatingAPool() throws {
        let chainAsset = CovCPJFixtures.chainAsset()
        let wallet = CovCPJFixtures.wallet()
        let router = CovCPJCreateConfirmRouterDouble()
        let view = CovCPJCreateConfirmViewDouble()
        let presenter = try StakingPoolCreateConfirmPresenter(
            interactor: CovCPJCreateConfirmInteractorDouble(),
            router: router,
            localizationManager: CovCPJFixtures.localizationManager(),
            viewModelFactory: StakingPoolCreateConfirmViewModelFactory(
                chainAsset: chainAsset, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
            ),
            createData: StakingPoolCreateData(
                poolId: 9, poolName: "Pool", amount: 10, depositor: wallet, root: wallet, nominator: wallet,
                bouncer: wallet, chainAsset: chainAsset
            ),
            balanceViewModelFactory: CovCPJFixtures.balanceFactory(chainAsset: chainAsset, wallet: wallet),
            logger: CovCPJLoggerDouble(),
            submissionAuthorizer: CovCPJAuthorizerDouble()
        )
        presenter.didLoad(view: view)

        try check(
            fail: { presenter.didReceive(extrinsicResult: .failure($0)) },
            sheets: { Self.sheets(router.sheetViewModels) },
            failures: { router.extrinsicFailedCount + router.presentedErrors.count }
        )
    }

    func testChangingPoolRoles() throws {
        let router = CovCPJRolesRouterDouble()
        let view = CovCPJRolesViewDouble()
        let presenter = try OperationScreens.poolRoles(router: router)
        presenter.didLoad(view: view)

        try check(
            fail: { presenter.didReceive(extrinsicResult: .failure($0)) },
            sheets: { Self.sheets(router.sheetViewModels) },
            failures: { router.extrinsicFailedCount + router.presentedErrors.count }
        )
    }

    func testChangingTheRewardDestination() throws {
        let wireframe = CovCBPRDCWireframeDouble()
        let presenter = OperationScreens.rewardDestination(wireframe: wireframe)
        let view = CovCBPRDCViewDouble()
        view.localizationManager = try CovCPJFixtures.localizationManager()
        presenter.view = view

        try check(
            fail: { presenter.didSubmitRewardDest(result: .failure($0)) },
            sheets: { Self.sheets(view.recorder.presentedControllers) },
            failures: { wireframe.extrinsicFailedCount }
        )
    }

    func testChangingTheController() throws {
        let wireframe = CovCABCACWireframe()
        let view = CovCABCACView()
        view.localizationManager = try CovCPJFixtures.localizationManager()
        let interactor = CovCABCACInteractor()
        let presenter = try OperationScreens.controller(wireframe: wireframe)
        presenter.view = view
        presenter.wireframe = wireframe
        presenter.interactor = interactor

        try check(
            fail: { presenter.didConfirmed(result: .failure($0)) },
            sheets: { Self.sheets(view.presentedControllers) },
            failures: { wireframe.extrinsicFailedCalls }
        )
    }

    func testClaimingVestedTokens() throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let chainAsset = CovJFinClaimFixture.ormlChainAsset(precision: 2)
        let balance = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo, selectedMetaAccount: wallet
        )
        let router = CovJFinClaimRouter()
        let presenter = try ClaimCrowdloanRewardsPresenter(
            interactor: CovJFinClaimInteractor(), router: router,
            localizationManager: CovCPJFixtures.localizationManager(), logger: Logger.shared, chainAsset: chainAsset,
            balanceViewModelFactory: balance,
            viewModelFactory: ClaimCrowdloanRewardViewModelFactory(
                balanceViewModelFactory: balance, chainAsset: chainAsset
            ),
            wallet: wallet, submissionAuthorizer: CovJFinAuthorizer()
        )
        let view = CovJFinClaimView()
        presenter.didLoad(view: view)

        try check(
            fail: presenter.didReceiveTxError,
            sheets: { Self.sheets(router.sheets) },
            failures: { router.errors.count }
        )
    }

    func testAddingLiquidity() throws {
        let f = try SupplyConfirmFixture()
        f.ready()
        try check(
            confirm: f.presenter.didTapConfirmButton,
            fail: { f.presenter.didReceiveSubmitError(error: $0) },
            submissions: { f.interactor.submissions.count },
            sheets: { Self.sheets(f.router.alerts) },
            failures: { 0 }
        )
    }

    /// The confirmation has a presenter of its own, which must show what it says on the confirmation.
    func testRemovingLiquidity() throws {
        let data = PolkaswapContractFixture()
        let router = LiquidityRemoveRouterSpy()
        let view = RemoveConfirmView()
        let presenter = try LiquidityPoolRemoveLiquidityPresenter(
            interactor: LiquidityRemoveInteractorSpy(), router: router,
            localizationManager: CovCPJFixtures.localizationManager(),
            wallet: data.wallet, logger: Logger.shared, chain: data.chain,
            liquidityPair: LiquidityPair(
                pairId: "aaa-bbb", chainId: data.chain.chainId, baseAssetId: "aaa", targetAssetId: "bbb"
            ),
            dataValidatingFactory: SendDataValidatingFactory(presentable: router),
            confirmViewModelFactory: LiquidityPoolSupplyConfirmViewModelFactoryDefault(),
            removeInfo: LiquidityFeeRequestFixture().info(2), didSubmitTransactionClosure: { _ in }
        )
        presenter.didLoad(view: view as LiquidityPoolRemoveLiquidityConfirmViewInput)

        try check(
            fail: { presenter.didReceiveSubmitError(error: $0) },
            sheets: { Self.sheets(router.alerts) },
            failures: { 0 }
        )
    }

    /// The quote was used: closing the sheet ends the swap flow, as a sent swap does.
    func testSwapping() throws {
        let router = SwapRouter()
        var completed = 0
        let presenter = try PolkaswapSwapConfirmationPresenter(
            params: CovDSwapFixtures.params(),
            viewModelFactory: PolkaswapSwapConfirmationViewModelFactory(),
            interactor: CovDSwapConfirmationInteractorSpy(),
            router: router,
            completeClosure: { completed += 1 },
            localizationManager: CovCPJFixtures.localizationManager(),
            submissionAuthorizer: CovDSubmissionAuthorizerStub()
        )
        let view = PolkaswapSwapConfirmationViewController(output: presenter, localizationManager: LocalizationManager.shared)
        view.loadViewIfNeeded()
        defer { withExtendedLifetime(view) {} }

        try check(
            fail: { presenter.didReceive(extrinsicResult: .failure($0)) },
            sheets: { Self.sheets(router.viewModels) },
            failures: { router.errors.count }
        )

        let unknown = try XCTUnwrap(router.viewModels.first)
        unknown.dismissCompletion?()
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(router.dismissCount, 1)
        for held in router.viewModels.dropFirst() {
            held.dismissCompletion?()
        }
        XCTAssertEqual(completed, 1, "Nothing was sent: the flow stays")
        XCTAssertEqual(router.dismissCount, 1)
    }

    // MARK: - Helpers

    private struct Sheet {
        let text: String
    }

    /// With `confirm`, the screen itself must refuse the second confirm after an unknown outcome.
    private func check(
        confirm: (() -> Void)? = nil,
        fail: (Error) -> Void,
        submissions: () -> Int = { 0 },
        sheets: () -> [Sheet],
        failures: () -> Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let locale = Locale(identifier: "en")

        // Held, settled: nothing was sent, so the screen stays usable. The sheet says what the gate said.
        let notSent: [PendingSendError] = [
            .priorSendUnresolved(canReplace: false), .priorSendSucceeded(hash: lostHash), .priorSendCheckFailed
        ]
        var confirmed = 0
        for error in [.outcomeUnknown(hash: lostHash)] + notSent where confirm == nil {
            try assertSheet(for: error, locale, fail, sheets, failures, file: file, line: line)
        }
        guard let confirm else {
            return
        }
        for error in notSent + [.outcomeUnknown(hash: lostHash)] {
            confirm()
            confirmed += 1
            XCTAssertEqual(submissions(), confirmed, "The screen is usable before \(error)", file: file, line: line)
            try assertSheet(for: error, locale, fail, sheets, failures, file: file, line: line)
        }
        confirm()
        XCTAssertEqual(submissions(), confirmed, "An unknown outcome ends the screen", file: file, line: line)
    }

    private func assertSheet(
        for error: PendingSendError,
        _ locale: Locale,
        _ fail: (Error) -> Void,
        _ sheets: () -> [Sheet],
        _ failures: () -> Int,
        file: StaticString,
        line: UInt
    ) throws {
        let before = sheets().count
        fail(error)
        XCTAssertEqual(sheets().count, before + 1, "No sheet for \(error)", file: file, line: line)
        XCTAssertEqual(failures(), 0, "\(error) was shown as a failure", file: file, line: line)
        guard sheets().count == before + 1, let text = sheets().last?.text else {
            return
        }
        XCTAssertTrue(text.contains(error.title(locale: locale)), "\(error): \(text)", file: file, line: line)
        XCTAssertTrue(text.contains(error.message(locale: locale)), "\(error): \(text)", file: file, line: line)
    }

    private static func sheets(_ viewModels: [SheetAlertPresentableViewModel]) -> [Sheet] {
        viewModels.map { Sheet(text: [$0.title, $0.message ?? ""].joined(separator: "\n")) }
    }

    private static func sheets(_ controllers: [UIViewController]) -> [Sheet] {
        controllers.compactMap { $0 as? SheetAletViewController }.map { controller in
            controller.loadViewIfNeeded()
            return Sheet(text: CovDFixtures.allLabels(in: controller.view).compactMap(\.text).joined(separator: "\n"))
        }
    }
}

private final class RemoveConfirmView: UIViewController, LiquidityPoolRemoveLiquidityConfirmViewInput {
    func didReceiveNetworkFee(fee _: BalanceViewModelProtocol?) {}
    func setButtonLoadingState(isLoading _: Bool) {}
    func didReceiveConfirmViewModel(_: LiquidityPoolSupplyConfirmViewModel?) {}
}

private final class SwapRouter: CovDRouterSpy, PolkaswapSwapConfirmationRouterInput {
    private(set) var viewModels: [SheetAlertPresentableViewModel] = []

    override func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        viewModels.append(viewModel)
    }

    func complete(
        on _: ControllerBackedProtocol?,
        hashString _: String,
        chainAsset _: ChainAsset,
        completeClosure _: (() -> Void)?
    ) {}
}

/// The confirmations that have no fixture of their own, with stand-ins for everything but the presenter.
@MainActor
enum OperationScreens {
    static func poolJoin(
        interactor: CovCPJJoinConfirmInteractorDouble = .init(),
        router: CovCPJJoinConfirmRouterDouble
    ) throws -> StakingPoolJoinConfirmPresenter {
        let chainAsset = CovCPJFixtures.chainAsset()
        let wallet = CovCPJFixtures.wallet()
        return try StakingPoolJoinConfirmPresenter(
            interactor: interactor,
            router: router,
            localizationManager: CovCPJFixtures.localizationManager(),
            viewModelFactory: StakingPoolJoinConfirmViewModelFactory(
                chainAsset: chainAsset, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
            ),
            inputAmount: 4,
            pool: CovCPJFixtures.pool(id: "5", name: "Alpha", points: 100, members: 3),
            wallet: wallet,
            chainAsset: chainAsset,
            balanceViewModelFactory: CovCPJFixtures.balanceFactory(chainAsset: chainAsset, wallet: wallet),
            logger: CovCPJLoggerDouble(),
            submissionAuthorizer: CovCPJAuthorizerDouble()
        )
    }

    static func poolRoles(router: CovCPJRolesRouterDouble) throws -> PoolRolesConfirmPresenter {
        let chainAsset = CovCPJFixtures.chainAsset()
        let wallet = CovCPJFixtures.wallet()
        return try PoolRolesConfirmPresenter(
            interactor: CovCPJRolesInteractorDouble(),
            router: router,
            balanceViewModelFactory: CovCPJFixtures.balanceFactory(chainAsset: chainAsset, wallet: wallet),
            viewModelFactory: PoolRolesConfirmViewModelFactory(chainAsset: chainAsset),
            localizationManager: CovCPJFixtures.localizationManager(),
            roles: CovCPJFixtures.roles(),
            chainAsset: chainAsset,
            wallet: wallet,
            logger: CovCPJLoggerDouble(),
            submissionAuthorizer: CovCPJAuthorizerDouble()
        )
    }

    static func rewardDestination(wireframe: CovCBPRDCWireframeDouble) -> StakingRewardDestConfirmPresenter {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 10)
        let wallet = AccountGenerator.generateMetaAccount()
        return StakingRewardDestConfirmPresenter(
            interactor: CovCBPRDCInteractorDouble(),
            wireframe: wireframe,
            rewardDestination: .restake,
            confirmModelFactory: StakingRewardDestConfirmVMFactory(iconGenerator: UniversalIconGenerator()),
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.displayInfo, selectedMetaAccount: wallet
            ),
            dataValidatingFactory: StakingDataValidatingFactory(presentable: wireframe),
            chain: chain, asset: asset, wallet: wallet, logger: nil,
            submissionAuthorizer: CovCBPRDCAuthorizerStub()
        )
    }

    static func controller(wireframe: CovCABCACWireframe) throws -> ControllerAccountConfirmationPresenter {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 10)
        let wallet = AccountGenerator.generateMetaAccount()
        return try ControllerAccountConfirmationPresenter(
            controllerAccountItem: XCTUnwrap(wallet.fetch(for: chain.accountRequest())),
            chain: chain, asset: asset, selectedAccount: wallet, iconGenerator: UniversalIconGenerator(),
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.displayInfo, selectedMetaAccount: wallet
            ),
            dataValidatingFactory: StakingDataValidatingFactory(presentable: wireframe),
            logger: Logger.shared, submissionAuthorizer: CovCABCACAuthorizer()
        )
    }
}
