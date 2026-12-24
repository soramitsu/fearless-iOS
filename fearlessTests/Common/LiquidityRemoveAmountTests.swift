@testable import fearless
import XCTest

final class LiquidityRemoveAmountTests: XCTestCase {
    func testSetupConnectsInteractorOutputOnce() throws {
        let fixture = try LiquidityRemoveFixture()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
    }

    func testBaseInputRecalculatesTargetUsingEachAssetPrecision() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(2)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 2)
        XCTAssertEqual(info.targetAssetAmount, 4)
        XCTAssertEqual(info.baseAsset.precision, 3)
        XCTAssertEqual(info.targetAsset.precision, 4)
    }

    func testTargetInputRecalculatesBaseUsingEachAssetPrecision() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateToAmount(6)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 3)
        XCTAssertEqual(info.targetAssetAmount, 6)
    }

    func testCallUsesNaturalReservesIssuanceAndSlippage() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(2)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetReserves, 100)
        XCTAssertEqual(info.totalIssuances, 10)
        XCTAssertEqual(info.slippage, Decimal(string: "0.5"))
        XCTAssertEqual(info.assetDesired, Decimal(string: "0.2"))
        XCTAssertEqual(info.amountMinA, Decimal(string: "1.99"))
        XCTAssertEqual(info.amountMinB, Decimal(string: "3.98"))
    }

    func testBaseQuarterUsesDepositedShareInsteadOfUnpooledWalletBalance() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.25)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, Decimal(string: "2.5"))
        XCTAssertEqual(info.targetAssetAmount, 5)
    }

    func testTargetQuarterUsesDepositedShareInsteadOfUnpooledWalletBalance() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectToAmountPercentage(0.25)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, Decimal(string: "2.5"))
        XCTAssertEqual(info.targetAssetAmount, 5)
    }

    func testBaseMaximumUsesBothDepositedAmounts() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectFromAmountPercentage(1)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 10)
        XCTAssertEqual(info.targetAssetAmount, 20)
    }

    func testTargetMaximumUsesBothDepositedAmounts() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectToAmountPercentage(1)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 10)
        XCTAssertEqual(info.targetAssetAmount, 20)
    }

    func testMissingIssuanceCannotProduceARequest() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves())
        fixture.presenter.updateFromAmount(2)
        XCTAssertTrue(fixture.interactor.fees.isEmpty)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testMissingReservesCannotProduceARequest() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.presenter.didReceiveTotalIssuance(totalIssuance: 10000)
        fixture.presenter.updateFromAmount(2)
        XCTAssertTrue(fixture.interactor.fees.isEmpty)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testLatestUserPoolSnapshotDeterminesMaximum() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.didReceiveUserPool(pool: fixture.pool(base: 3, target: 6))
        fixture.presenter.selectFromAmountPercentage(1)
        let info = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(info.baseAssetAmount, 3)
        XCTAssertEqual(info.targetAssetAmount, 6)
    }

    func testNoUserPositionCannotInventAWithdrawal() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.didReceiveUserPool(pool: nil)
        fixture.presenter.selectFromAmountPercentage(1)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.interactor.fees.isEmpty)
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }
}
