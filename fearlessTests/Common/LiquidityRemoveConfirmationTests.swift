import SoraFoundation
import SSFPools
@testable import fearless
import UIKit
import XCTest

@MainActor
final class LiquidityRemoveConfirmationTests: XCTestCase {
    func testConfirmationImmediatelyEstimatesReviewedAmounts() throws {
        let fixture = try LiquidityConfirmationFixture()
        let estimate = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(estimate.baseAssetAmount, 2)
        XCTAssertEqual(estimate.targetAssetAmount, 4)
    }

    func testConfirmationPreservesReviewedReservesAndIssuancePrecision() throws {
        let fixture = try LiquidityConfirmationFixture()
        let estimate = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(estimate.baseAssetReserves, 100)
        XCTAssertEqual(estimate.totalIssuances, 10)
        XCTAssertEqual(estimate.assetDesired, Decimal(string: "0.2"))
    }

    func testConfirmationPoolRefreshStillEstimatesReviewedWithdrawal() throws {
        let fixture = try LiquidityConfirmationFixture()
        let source = try LiquidityRemoveFixture()
        fixture.presenter.didReceiveUserPool(pool: source.pool(base: 5, target: 10))
        fixture.presenter.didReceivePoolReserves(reserves: source.reserves())
        fixture.presenter.didReceiveTotalIssuance(totalIssuance: 10000)
        let estimate = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(estimate.baseAssetAmount, 2)
        XCTAssertEqual(estimate.targetAssetAmount, 4)
    }

    func testConfirmationDisplaysNativeFee() async throws {
        let fixture = try LiquidityConfirmationFixture()
        fixture.presenter.didReceiveFee(125)
        await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "1.25 XOR")
    }

    func testConfirmationFeeFailureClearsOldDisplay() async throws {
        let fixture = try LiquidityConfirmationFixture()
        fixture.presenter.didReceiveFee(125)
        await drain()
        fixture.presenter.didReceiveFeeError(CommonError.internal)
        await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "SORA-FEE")
        XCTAssertTrue(fixture.router.alerts.isEmpty)
        fixture.presenter.didTapFeeInfo()
        XCTAssertTrue(fixture.router.alerts.last?.message?.hasSuffix("SORA-FEE") == true)
    }

    func testBackDismissesConfirmationOwner() throws {
        let fixture = try LiquidityConfirmationFixture()
        fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

private final class LiquidityConfirmationView: UIViewController,
    LiquidityPoolRemoveLiquidityConfirmViewInput {
    var fees: [BalanceViewModelProtocol?] = []
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?) { fees.append(fee) }
    func setButtonLoadingState(isLoading _: Bool) {}
    func didReceiveConfirmViewModel(_: LiquidityPoolSupplyConfirmViewModel?) {}
}

private final class LiquidityConfirmationFixture {
    let interactor = LiquidityRemoveInteractorSpy()
    let router = LiquidityRemoveRouterSpy()
    let view = LiquidityConfirmationView()
    let presenter: LiquidityPoolRemoveLiquidityPresenter

    init() throws {
        let data = LiquidityFeeRequestFixture()
        presenter = try LiquidityPoolRemoveLiquidityPresenter(
            interactor: interactor, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            wallet: data.data.wallet, logger: Logger.shared, chain: data.data.chain,
            liquidityPair: LiquidityPair(
                pairId: "aaa-bbb", chainId: data.data.chain.chainId,
                baseAssetId: "aaa", targetAssetId: "bbb"
            ),
            dataValidatingFactory: SendDataValidatingFactory(presentable: router),
            confirmViewModelFactory: LiquidityPoolSupplyConfirmViewModelFactoryDefault(),
            removeInfo: data.info(2), didSubmitTransactionClosure: { _ in }
        )
        presenter.didLoad(view: view as LiquidityPoolRemoveLiquidityConfirmViewInput)
    }
}
