import XCTest
@testable import fearless

final class SupplyAbsoluteBalanceRefreshTests: XCTestCase {
    func testAbsoluteBaseInputKeepsItsFeeAcrossBalanceOnlyUpdate() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        let feeRequests = fixture.interactor.fees.count
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 50000)), for: fixture.data.from
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.interactor.fees.count, feeRequests)
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 2)
        XCTAssertEqual(fixture.router.previews.last?.targetAssetAmount, 4)
    }

    func testAbsoluteTargetInputKeepsItsFeeAcrossBalanceOnlyUpdate() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.updateToAmount(8); fixture.presenter.didReceiveFee(100)
        let feeRequests = fixture.interactor.fees.count
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 500_000)), for: fixture.data.toAsset
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.interactor.fees.count, feeRequests)
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 4)
        XCTAssertEqual(fixture.router.previews.last?.targetAssetAmount, 8)
    }

    func testPercentageBalanceUpdateStillRequiresNewFee() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5); fixture.presenter.didReceiveFee(100)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 40000)), for: fixture.data.from
        )
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.baseAssetAmount, 20)
        XCTAssertEqual(fixture.router.previews.last?.targetAssetAmount, 40)
    }
}
