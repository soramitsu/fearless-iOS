import BigInt
import XCTest
@testable import fearless

final class LiquiditySupplyValidationTests: XCTestCase {
    func testValidAmountBuildsExactPreview() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 2)
        XCTAssertEqual(preview.targetAssetAmount, 4)
        XCTAssertEqual(preview.slippageTolerance, Decimal(string: "0.5"))
        XCTAssertEqual(preview.availablePools?.first?.pairId, fixture.pair.pairId)
    }

    /// They were dropped, and with no other change to report they never came again.
    func testBalancesThatArriveBeforeTheScreenAppearsAreKept() throws {
        let fixture = try LiquiditySupplyFixture(balancesArriveFirst: true)
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves())
        fixture.presenter.updateFromAmount(2)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 2)
        XCTAssertEqual(fixture.router.previews.last?.targetAssetAmount, 4)
    }

    func testNegativeBaseAmountCannotReachPreview() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(-1); fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testNegativeTargetAmountCannotReachPreview() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateToAmount(-2); fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testZeroAmountsCannotReachPreview() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(0); fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testBaseBalanceCannotBeExceeded() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(101); fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testPairedTargetBalanceCannotBeExceeded() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 39999)),
            for: fixture.data.toAsset
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testSeparateNativeFeeBalanceIsRequired() throws {
        try assertNativeBalance(0, allowed: false)
    }

    func testOneNativePlankBelowFeeIsRejected() throws {
        try assertNativeBalance(99, allowed: false)
    }

    func testExactNativeFeeBalanceIsAccepted() throws {
        try assertNativeBalance(100, allowed: true)
    }

    func testNewBaseAmountWaitsForItsOwnFee() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.updateFromAmount(3)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 3)
    }

    func testNewTargetAmountWaitsForItsOwnFee() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.updateToAmount(8)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.targetAssetAmount, 8)
    }

    private func assertNativeBalance(_ balance: BigUInt, allowed: Bool) throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: balance)),
            for: fixture.data.native
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(!fixture.router.previews.isEmpty, allowed)
    }
}
