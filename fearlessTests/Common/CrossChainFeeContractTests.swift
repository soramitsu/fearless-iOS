import BigInt
import SSFExtrinsicKit
import XCTest
@testable import fearless

final class CrossChainFeeContractTests: XCTestCase {
    func testUnrepresentableOriginFeeClearsPreviousReadyQuote() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveOriginFee(result: .success(SSFExtrinsicKit.RuntimeDispatchInfo(
            inclusionFee: SSFExtrinsicKit.FeeDetails(baseFee: BigUInt(10).power(200), lenFee: 0, adjustedWeightFee: 0)
        )))
        XCTAssertNil(fixture.view.originFee)
        XCTAssertEqual(fixture.view.loading.last, true)
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testZeroOriginFeeRemainsAValidReadyQuote() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.originFee(0)
        XCTAssertNotNil(fixture.view.originFee)
        XCTAssertEqual(fixture.view.loading.last, false)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testReadyDependenciesStopLoading() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        XCTAssertEqual(fixture.view.loading.last, false)
    }

    func testOriginFeeErrorClearsDisplayedFeeAndReadiness() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveOriginFee(result: .failure(URLError(.timedOut)))
        XCTAssertNil(fixture.view.originFee)
        XCTAssertEqual(fixture.view.loading.last, true)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testDestinationFeeErrorClearsDisplayedFeeAndReadiness() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveDestinationFee(result: .failure(URLError(.timedOut)))
        XCTAssertNil(fixture.view.destinationFee)
        XCTAssertEqual(fixture.view.loading.last, true)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testMissingDestinationFeeClearsPreviousQuote() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); try fixture.destinationFee(nil)
        XCTAssertNil(fixture.view.destinationFee)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testAmountEditInvalidatesBothPreviousFeeViews() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.update(3)
        XCTAssertNil(fixture.view.originFee)
        XCTAssertNil(fixture.view.destinationFee)
        XCTAssertEqual(fixture.view.loading.last, true)
    }

    func testAmountEditCannotUsePreviouslyCompletedQuotes() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.update(3)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testOnlyFreshOriginQuoteDoesNotCompleteNewAmountReadiness() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.update(3)
        try fixture.originFee(0.15)
        XCTAssertEqual(fixture.view.loading.last, true)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testBothFreshQuotesEnableUpdatedAmount() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.update(3)
        try fixture.originFee(0.15); try fixture.destinationFee(0.3)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.first?.destChainFeeDecimal, Decimal(string: "0.3"))
    }

    func testFeeFailureThenFreshSuccessRecovers() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveDestinationFee(result: .failure(URLError(.timedOut)))
        try fixture.destinationFee(0.3); fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testMissingConfirmationDependenciesBlocksNavigation() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.interactor.deps = nil
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testClearedAssetSelectionDoesNotDiscardCurrentForm() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.assetSelection(didCompleteWith: nil, contextTag: nil)
        fixture.presenter.didTapContinueButton(); XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testSelectedAssetResetClearsDestinationView() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.assetSelection(didCompleteWith: fixture.origin, contextTag: nil)
        XCTAssertNil(fixture.view.destination)
        XCTAssertNil(fixture.view.originFee); XCTAssertNil(fixture.view.destinationFee)
    }
}
