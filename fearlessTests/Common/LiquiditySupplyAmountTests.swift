import XCTest
@testable import fearless

final class LiquiditySupplyAmountTests: XCTestCase {
    func testBaseAmountUsesBothReservePrecisions() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(3)
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 3)
        XCTAssertEqual(quote.targetAssetAmount, 6)
        XCTAssertEqual(quote.slippage, Decimal(string: "0.5"))
    }

    func testTargetAmountUsesInverseReserveRatio() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateToAmount(10)
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 5)
        XCTAssertEqual(quote.targetAssetAmount, 10)
    }

    func testBasePercentageUsesWalletBalance() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.25)
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 25)
        XCTAssertEqual(quote.targetAssetAmount, 50)
    }

    func testTargetPercentageUsesWalletBalance() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectToAmountPercentage(0.25)
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 25)
        XCTAssertEqual(quote.targetAssetAmount, 50)
    }

    func testBasePercentageRecalculatesPairedAmountAfterBalanceRefresh() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 40000)),
            for: fixture.data.from
        )
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 20)
        XCTAssertEqual(quote.targetAssetAmount, 40)
    }

    func testTargetPercentageRecalculatesPairedAmountAfterBalanceRefresh() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectToAmountPercentage(0.5)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 400_000)),
            for: fixture.data.toAsset
        )
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 10)
        XCTAssertEqual(quote.targetAssetAmount, 20)
    }

    func testReserveRefreshRequotesDesiredBaseAmount() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000))
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 2)
        XCTAssertEqual(quote.targetAssetAmount, 6)
    }

    func testReserveRefreshRequotesDesiredTargetAmount() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateToAmount(6)
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000))
        let quote = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(quote.baseAssetAmount, 2)
        XCTAssertEqual(quote.targetAssetAmount, 6)
    }

    func testBaseAbsoluteAmountDoesNotChangeWithWalletBalance() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 50000)),
            for: fixture.data.from
        )
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 2)
        XCTAssertEqual(preview.targetAssetAmount, 4)
    }

    func testTargetAbsoluteAmountDoesNotChangeWithWalletBalance() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateToAmount(8)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 500_000)),
            for: fixture.data.toAsset
        )
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 4)
        XCTAssertEqual(preview.targetAssetAmount, 8)
    }

    func testDesiredSideSwitchUsesLatestInput() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(3)
        fixture.presenter.updateToAmount(10)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 5)
        XCTAssertEqual(preview.targetAssetAmount, 10)
    }

    func testBaseRatioMultipliesBeforeDivisionToPreserveExactCancellation() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(base: 3000, target: 10000))
        fixture.presenter.updateFromAmount(3)
        XCTAssertEqual(fixture.interactor.fees.last?.targetAssetAmount, 1)
    }

    func testTargetRatioMultipliesBeforeDivisionToPreserveExactCancellation() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(base: 1000, target: 30000))
        fixture.presenter.updateToAmount(3)
        XCTAssertEqual(fixture.interactor.fees.last?.baseAssetAmount, 1)
    }
}
