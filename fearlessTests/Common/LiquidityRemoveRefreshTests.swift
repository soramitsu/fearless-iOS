import BigInt
@testable import fearless
import XCTest

final class LiquidityRemoveRefreshTests: XCTestCase {
    func testNativeFeeCannotBePaidFromWithdrawnTokens() throws {
        try assertNativeBalance(0, permitsPreview: false)
    }

    func testOneNativePlankBelowFeeRejectsPreview() throws {
        try assertNativeBalance(99, permitsPreview: false)
    }

    func testExactNativeFeeBalancePermitsPreview() throws {
        try assertNativeBalance(100, permitsPreview: true)
    }

    func testNativeBalanceFailureInvalidatesPreviousBalance() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveAccountInfo(
            result: .failure(CommonError.internal),
            for: fixture.data.native
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testFeeFailureInvalidatesPreviousFee() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveFeeError(CommonError.internal)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testIssuanceFailureInvalidatesPreviousPoolData() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveTotalIssuanceError(error: CommonError.internal)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testReservesFailureInvalidatesPreviousPoolData() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceivePoolReservesError(error: CommonError.internal)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testPoolFailureInvalidatesPreviousPosition() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveUserPoolError(error: CommonError.internal)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testZeroTargetReserveRejectsPreview() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 0))
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testBasePercentageRecalculatesBothAmountsAfterPositionRefresh() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5)
        fixture.presenter.didReceiveUserPool(pool: fixture.pool(base: 4, target: 8))
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
    }

    func testTargetPercentageRecalculatesBothAmountsAfterPositionRefresh() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectToAmountPercentage(0.5)
        fixture.presenter.didReceiveUserPool(pool: fixture.pool(base: 4, target: 8))
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
    }

    func testReserveRefreshKeepsBaseInputAndRecalculatesTarget() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000))
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 6)
    }

    func testReserveRefreshKeepsTargetInputAndRecalculatesBase() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateToAmount(6)
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000))
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 6)
    }

    func testWalletBalanceRefreshDoesNotChangeDepositedPercentage() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 200_000)),
            for: fixture.data.from
        )
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let info = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(info.baseAssetAmount, 5)
        XCTAssertEqual(info.targetAssetAmount, 10)
    }

    func testMissingPositionCannotReusePreviousWithdrawal() throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveUserPool(pool: nil)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testNewAmountWaitsForItsFee() throws {
        let fixture = try readyForPreview()
        fixture.presenter.updateFromAmount(3)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 3)
    }

    private func readyForPreview() throws -> LiquidityRemoveFixture {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(2)
        fixture.presenter.didReceiveFee(100)
        return fixture
    }

    private func assertNativeBalance(_ balance: BigUInt, permitsPreview: Bool) throws {
        let fixture = try readyForPreview()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: balance)),
            for: fixture.data.native
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(!fixture.router.previews.isEmpty, permitsPreview)
    }
}
