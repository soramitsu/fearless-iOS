import BigInt
import XCTest
@testable import fearless

final class CrossChainAmountContractTests: XCTestCase {
    func testReadyFlowConfirmsExactAmountAndReviewedRoute() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didTapContinueButton()
        let data = try XCTUnwrap(fixture.router.confirmations.first)
        XCTAssertEqual(
            data.amount,
            Decimal(2).toSubstrateAmount(precision: Int16(fixture.origin.asset.precision))
        )
        XCTAssertEqual(data.recipientAddress, fixture.recipient)
        XCTAssertEqual(data.originChainAsset.chainAssetId, fixture.origin.chainAssetId)
        XCTAssertEqual(data.destChainModel.chainId, fixture.destination.chainId)
        XCTAssertEqual(data.wallet.metaId, fixture.wallet.metaId)
    }

    func testAbsoluteAmountIsForwardedToFeeEstimator() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.update(17.25)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "17.25"))
    }

    func testAmountChangeBeforeDestinationDoesNotEstimate() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.update(7)
        XCTAssertTrue(fixture.interactor.estimates.isEmpty)
    }

    func testFullPercentageReservesDestinationFeeOnce() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        try fixture.balance(100)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "99.8"))
        XCTAssertEqual(fixture.view.amount?.decimalAmount, Decimal(string: "99.8"))
    }

    func testHalfPercentageReservesDestinationFeeOnce() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.balance(100)
        fixture.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "49.9"))
    }

    func testNativeMinimumIsNotSubtractedFromAnotherToken() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveExistentialDeposit(result: .success(1000))
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "99.8"))
    }

    func testUtilityBalanceUpdateCannotOverwriteTransferAssetBalance() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        try fixture.balance(3, asset: fixture.native)
        fixture.presenter.didReceiveExistentialDeposit(result: .success(0))
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "99.8"))
    }

    func testForeignChainBalanceCannotOverwriteSelectedBalance() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        try fixture.balance(7, asset: fixture.foreignAsset())
        fixture.presenter.didReceiveExistentialDeposit(result: .success(0))
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "99.8"))
    }

    func testOtherWalletBalanceCannotOverwriteSelectedBalance() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        try fixture.balance(7, accountId: Data(repeating: 9, count: 32))
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, Decimal(string: "99.8"))
    }

    func testNilBalanceClearsPreviouslySpendableAmount() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(nil),
            accountId: fixture.accountId,
            chainAsset: fixture.origin
        )
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testBalanceFailureCannotKeepPreviousApprovalReady() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveAccountInfo(
            result: .failure(URLError(.timedOut)),
            accountId: fixture.accountId,
            chainAsset: fixture.origin
        )
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testFullPercentageNeverBecomesNegativeBelowDestinationFee() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.balance(0.1)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.view.amount?.decimalAmount ?? 0, 0)
        XCTAssertGreaterThanOrEqual(fixture.interactor.estimates.last?.amount ?? 0, 0)
    }

    func testAbsoluteTransferAlsoReservesDestinationFee() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(amount: 99.9)
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testInsufficientNativeFeeBalanceBlocksTransfer() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture
            .balance(0.01, asset: fixture.native)
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testOriginFeeUsesUtilityPrecision() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.originFee(1.25)
        XCTAssertTrue(fixture.view.originFee?.amount.contains("1.25") == true)
    }

    func testCurrentBalanceRecoveryReenablesValidTransfer() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.balance(0)
        try fixture.balance(100); fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testRapidRepeatedContinueCannotPushDuplicateConfirmation() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didTapContinueButton(); fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testConfirmationCanBeReviewedAgainAfterReturning() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didTapContinueButton()
        fixture.presenter.didAppear()
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 2)
        XCTAssertEqual(fixture.router.confirmations.first?.amount, fixture.router.confirmations.last?.amount)
    }
}
