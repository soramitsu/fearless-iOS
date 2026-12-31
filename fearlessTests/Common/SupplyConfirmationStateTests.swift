import XCTest
@testable import fearless

@MainActor
final class SupplyConfirmationStateTests: XCTestCase {
    func testSetupConnectsCurrentOutput() throws {
        let fixture = try SupplyConfirmFixture()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
    }

    func testInitialEstimateUsesReviewedAmountsAndSlippage() throws {
        let fixture = try SupplyConfirmFixture()
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
        XCTAssertEqual(info.slippage, Decimal(string: "0.5"))
    }

    func testInitialViewDisplaysBothReviewedAmountsAndSymbols() async throws {
        let fixture = try SupplyConfirmFixture(); await drain()
        let model = try XCTUnwrap(fixture.view.confirmations.last ?? nil)
        XCTAssertTrue(model.amountsText.string.contains("2.000 AAA"), model.amountsText.string)
        XCTAssertTrue(model.amountsText.string.contains("4.000 BBB"), model.amountsText.string)
    }

    func testInitialViewShowsLoadingUntilFeeArrives() async throws {
        let fixture = try SupplyConfirmFixture(); await drain()
        XCTAssertEqual(fixture.view.loading.last, true)
        XCTAssertNil(fixture.view.fees.last ?? nil)
    }

    func testFeeUsesNativePrecision() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didReceiveFee(125); await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "1.25 XOR")
        XCTAssertEqual(fixture.view.loading.last, false)
    }

    func testFeeFailureClearsPreviouslyDisplayedFee() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didReceiveFee(125); await drain()
        fixture.presenter.didReceiveFeeError(CommonError.internal); await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "SORA-FEE")
    }

    func testFeeCanRecoverAfterFailure() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didReceiveFeeError(CommonError.internal)
        fixture.presenter.didReceiveFee(200); await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "2 XOR")
        XCTAssertEqual(fixture.view.loading.last, false)
    }

    func testReappearingViewWaitsForRefreshedFee() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didReceiveFee(125); await drain()
        fixture.presenter.handleViewAppeared(); await drain()
        XCTAssertEqual(fixture.view.loading.last, true)
        XCTAssertNil(fixture.view.fees.last ?? nil)
        XCTAssertEqual(fixture.interactor.fees.count, 2)
    }

    func testBackDismissesConfirmation() throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testFeeExplanationUsesSelectedLocale() throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didTapFeeInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.message,
            R.string.localizable.lpNetworkFeeAlertText(preferredLanguages: ["en"])
        )
    }

    func testYieldExplanationUsesSelectedLocale() throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didTapApyInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.title,
            R.string.localizable.lpApyAlertTitle(preferredLanguages: ["en"])
        )
    }

    func testCompletedTransactionDeliversHashAndCompletionView() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.ready(); fixture.presenter.didTapConfirmButton()
        fixture.presenter.didReceiveTransactionHash("0x123"); await drain()
        XCTAssertEqual(fixture.submittedHashes, ["0x123"])
        XCTAssertEqual(fixture.router.completions, ["0x123"])
        XCTAssertEqual(fixture.view.loading.last, false)
    }

    func testSubmitFailureEndsLoadingWithoutCompletion() async throws {
        let fixture = try SupplyConfirmFixture()
        fixture.ready(); fixture.presenter.didTapConfirmButton()
        fixture.presenter.didReceiveSubmitError(error: CommonError.internal); await drain()
        XCTAssertEqual(fixture.view.loading.last, false)
        XCTAssertTrue(fixture.submittedHashes.isEmpty)
        XCTAssertTrue(fixture.router.completions.isEmpty)
    }

    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
