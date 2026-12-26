@testable import fearless
import XCTest

final class LiquidityRemoveBoundaryTests: XCTestCase {
    func testNegativeBaseAmountCannotReachPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(-1)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testNegativeTargetAmountCannotReachPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateToAmount(-2)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testZeroAmountsCannotReachPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(0)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testZeroReserveCannotReachPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(1)
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(base: 0))
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testZeroIssuanceCannotReachPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(1)
        fixture.presenter.didReceiveTotalIssuance(totalIssuance: 0)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testMissingReservesInvalidatePreviousPreviewData() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(1)
        fixture.presenter.didReceivePoolReserves(reserves: nil)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testMissingIssuanceInvalidatesPreviousPreviewData() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(1)
        fixture.presenter.didReceiveTotalIssuance(totalIssuance: nil)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testValidBaseAmountBuildsExactPreview() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(2)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let info = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
    }

    func testAmountAboveDepositedShareIsRejectedEvenWithLargeWalletBalance() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(11)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testBasePercentageReflectsNewPoolShare() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.didReceiveUserPool(pool: fixture.pool(base: 4, target: 8))
        fixture.presenter.selectFromAmountPercentage(0.5)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
    }

    func testTargetPercentageReflectsNewPoolShare() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.didReceiveUserPool(pool: fixture.pool(base: 4, target: 8))
        fixture.presenter.selectToAmountPercentage(0.5)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
    }

    func testBackDismissesSetupView() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testFeeInformationExplainsNetworkFee() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.presenter.didTapFeeInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.title,
            R.string.localizable.lpNetworkFeeAlertTitle(preferredLanguages: ["en"])
        )
        XCTAssertEqual(
            fixture.router.alerts.last?.message,
            R.string.localizable.lpNetworkFeeAlertText(preferredLanguages: ["en"])
        )
    }

    func testAPYInformationExplainsPoolYield() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.presenter.didTapApyInfo()
        XCTAssertEqual(
            fixture.router.alerts.last?.title,
            R.string.localizable.lpApyAlertTitle(preferredLanguages: ["en"])
        )
    }
}
