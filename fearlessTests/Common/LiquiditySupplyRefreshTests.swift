import XCTest
@testable import fearless

final class LiquiditySupplyRefreshTests: XCTestCase {
    func testFeeFailureInvalidatesPreviousFee() throws {
        try assertCannotPreview { $0.presenter.didReceiveFeeError(CommonError.internal) }
    }

    func testNativeBalanceFailureInvalidatesPreviousBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.native)
        }
    }

    func testBaseBalanceFailureInvalidatesPreviousBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.from)
        }
    }

    func testTargetBalanceFailureInvalidatesPreviousBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.toAsset)
        }
    }

    func testMissingBaseAccountClearsSpendableBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .success(nil), for: $0.data.from)
        }
    }

    func testMissingTargetAccountClearsSpendableBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .success(nil), for: $0.data.toAsset)
        }
    }

    func testMissingNativeAccountClearsFeeBalance() throws {
        try assertCannotPreview {
            $0.presenter.didReceiveAccountInfo(result: .success(nil), for: $0.data.native)
        }
    }

    func testReservesFailureInvalidatesPairedAmounts() throws {
        try assertCannotPreview { $0.presenter.didReceivePoolReservesError(error: CommonError.internal) }
    }

    func testMissingReservesInvalidatePairedAmounts() throws {
        try assertCannotPreview { $0.presenter.didReceivePoolReserves(reserves: nil) }
    }

    func testZeroBaseReserveInvalidatesPairedAmounts() throws {
        try assertCannotPreview { $0.presenter.didReceivePoolReserves(reserves: $0.reserves(base: 0)) }
    }

    func testZeroTargetReserveInvalidatesPairedAmounts() throws {
        try assertCannotPreview { $0.presenter.didReceivePoolReserves(reserves: $0.reserves(target: 0)) }
    }

    func testFeeFailureThenSuccessCanRecover() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceiveFeeError(CommonError.internal)
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.count, 1)
    }

    func testReserveFailureThenSuccessRebuildsBothAmounts() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        fixture.presenter.didReceivePoolReservesError(error: CommonError.internal)
        fixture.presenter.didReceivePoolReserves(reserves: fixture.reserves(target: 3_000_000))
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 2)
        XCTAssertEqual(preview.targetAssetAmount, 6)
    }

    func testBalanceFailureThenSuccessRecoversPercentageCalculation() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5)
        fixture.presenter.didReceiveAccountInfo(
            result: .failure(CommonError.internal),
            for: fixture.data.from
        )
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 40000)),
            for: fixture.data.from
        )
        fixture.presenter.didReceiveFee(100)
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.baseAssetAmount, 20)
        XCTAssertEqual(preview.targetAssetAmount, 40)
    }

    private func assertCannotPreview(_ update: (LiquiditySupplyFixture) -> Void) throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        update(fixture)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }
}
