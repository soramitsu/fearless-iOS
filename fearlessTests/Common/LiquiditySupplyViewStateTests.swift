import XCTest
@testable import fearless

final class LiquiditySupplyViewStateTests: XCTestCase {
    func testInitialSetupConnectsInteractorAndRequestsMissingCatalog() throws {
        let fixture = try LiquiditySupplyFixture(availablePairs: false)
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertEqual(fixture.interactor.poolRequests, 1)
    }

    func testSuppliedCatalogAvoidsRedundantRequest() throws {
        let fixture = try LiquiditySupplyFixture()
        XCTAssertEqual(fixture.interactor.poolRequests, 0)
    }

    func testNewAmountClearsOldFeeAndDisplaysLoading() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview(); drain()
        fixture.presenter.updateFromAmount(3); drain()
        XCTAssertNil(fixture.view.fees.last ?? nil)
        XCTAssertEqual(fixture.view.loading.last, true)
    }

    func testCurrentFeeEndsLoadingAndShowsNativeFee() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview(); drain()
        XCTAssertEqual(fixture.view.loading.last, false)
        XCTAssertTrue(fixture.view.fees.last??.amount.contains("1") == true)
    }

    func testFeeFailureClearsStaleFeePresentation() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview(); drain()
        fixture.presenter.didReceiveFeeError(CommonError.internal); drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "SORA-FEE")
    }

    func testReserveRefreshPublishesRecalculatedTargetInput() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview(); drain()
        let oldCount = fixture.view.toInputs.count
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000)); drain()
        XCTAssertGreaterThan(fixture.view.toInputs.count, oldCount)
        XCTAssertEqual(fixture.view.toInputs.last??.decimalAmount, 6)
    }

    func testReserveLossClearsStaleCalculatedInput() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview(); drain()
        fixture.presenter.didReceivePoolReserves(reserves: nil); drain()
        XCTAssertNil(fixture.view.toInputs.last??.decimalAmount)
    }

    func testBackDismissesSetup() throws {
        let fixture = try LiquiditySupplyFixture()
        fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testFeeInfoUsesCurrentLocalizedExplanation() throws {
        let fixture = try LiquiditySupplyFixture()
        fixture.presenter.didTapFeeInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.message,
            R.string.localizable.lpNetworkFeeAlertText(preferredLanguages: ["en"])
        )
    }

    func testApyInfoUsesCurrentLocalizedExplanation() throws {
        let fixture = try LiquiditySupplyFixture()
        fixture.presenter.didTapApyInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.title,
            R.string.localizable.lpApyAlertTitle(preferredLanguages: ["en"])
        )
    }

    private func drain() {
        let delivered = expectation(description: "Main-thread view updates")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
    }
}
