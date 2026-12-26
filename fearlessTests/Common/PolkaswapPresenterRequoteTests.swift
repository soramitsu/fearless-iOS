@testable import fearless
import XCTest

final class PolkaswapPresenterRequoteTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MultiChainFeaturePolicy.update(.defaultConfig)
    }

    func testNativePercentageRequotesWhenCurrentFeeChangesSpendableAmount() throws {
        let fixture = try prepared(native: true)
        let original = try nextQuote(fixture) { fixture.presenter.selectFromAmountPercentage(1) }
        XCTAssertEqual(original.amount, "9900")
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "1000000")], params: original, errors: [])
        let current = try nextQuote(fixture) {
            fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
            fixture.presenter.didTapPreviewButton()
            XCTAssertTrue(fixture.router.previews.isEmpty)
        }
        XCTAssertEqual(current.amount, "9800")
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "990000")], params: current, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.fromAmount, 98)
    }

    func testNativePercentageKeepsCurrentQuoteWhenFeeHasNotChanged() throws {
        let fixture = try prepared(native: true)
        let params = try nextQuote(fixture) { fixture.presenter.selectFromAmountPercentage(1) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "1000000")], params: params, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.fromAmount, 99)
        XCTAssertEqual(fixture.interactor.quotes.count, 1)
    }

    func testSlippageChangeRequiresFeeForTheNewAbsoluteBound() throws {
        let fixture = try quoted()
        fixture.presenter.didReceive(market: .smart, slippadgeTolerance: 1)
        XCTAssertEqual(fixture.interactor.fees.last?.amount.slip, 29700)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.last?.minMaxValue, Decimal(string: "2.97"))
    }

    func testNewFeeUpdatesOpenConfirmationAfterNewQuote() throws {
        let fixture = try quoted()
        fixture.presenter.didTapPreviewButton()
        let confirmation = try XCTUnwrap(fixture.router.confirmation)
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(4) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "60000")], params: params, errors: [])
        XCTAssertTrue(confirmation.updates.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(confirmation.updates.last?.fromAmount, 4)
        XCTAssertEqual(confirmation.updates.last?.toAmount, 6)
    }

    func testChangingDesiredSideRequiresAQuoteInTheNewAssetUnits() throws {
        let fixture = try quoted()
        let params = try nextQuote(fixture) { fixture.presenter.didTapInput(variant: .desiredOutput) }
        XCTAssertEqual(params.amount, "30000")
        XCTAssertEqual(params.swapVariant, .desiredOutput)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testSwitchingPairRefreshesSubscriptionsAndMarketOwnership() throws {
        let fixture = try quoted()
        let previousSubscriptions = fixture.interactor.subscriptions
        _ = try nextQuote(fixture) { fixture.presenter.didTapSwitchInputsButton() }
        XCTAssertEqual(fixture.interactor.pairs.last?.0, fixture.data.toAsset)
        XCTAssertEqual(fixture.interactor.pairs.last?.1, fixture.data.from)
        XCTAssertEqual(fixture.interactor.subscriptions, previousSubscriptions + 1)
    }

    func testSwitchingPairPreservesEnteredValueAndChangesDesiredSide() throws {
        let fixture = try quoted()
        let params = try nextQuote(fixture) { fixture.presenter.didTapSwitchInputsButton() }
        XCTAssertEqual(params.fromAssetId, "bbb")
        XCTAssertEqual(params.toAssetId, "aaa")
        XCTAssertEqual(params.amount, "2000")
        XCTAssertEqual(params.swapVariant, .desiredOutput)
    }

    private func prepared(native: Bool = false) throws -> PolkaswapPresenterFixture {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        if native { fixture.presenter.assetSelection(didCompleteWith: fixture.data.native, contextTag: 0) }
        fixture.balances()
        return fixture
    }

    private func quoted() throws -> PolkaswapPresenterFixture {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: params, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        return fixture
    }

    private func nextQuote(_ fixture: PolkaswapPresenterFixture, action: () -> Void) throws -> PolkaswapQuoteParams {
        let received = expectation(description: "Quote for current input")
        var result: PolkaswapQuoteParams?
        fixture.interactor.onQuote = { params in result = params; received.fulfill() }
        action()
        wait(for: [received], timeout: 2)
        fixture.interactor.onQuote = nil
        return try XCTUnwrap(result)
    }
}
