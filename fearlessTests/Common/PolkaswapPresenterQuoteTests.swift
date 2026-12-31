import BigInt
import XCTest
@testable import fearless

final class PolkaswapPresenterQuoteTests: XCTestCase {
    override func setUp() {
        super.setUp(); MultiChainFeaturePolicy.update(.defaultConfig)
    }

    override func tearDown() {
        MultiChainFeaturePolicy.update(.defaultConfig); super.tearDown()
    }

    func testRapidInputChangesDebounceToLatestInput() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) {
            fixture.presenter.updateFromAmount(2)
            fixture.presenter.updateFromAmount(4)
        }
        XCTAssertEqual(params.amount, "4000")
        XCTAssertEqual(fixture.interactor.quotes.count, 1)
    }

    func testDesiredOutputRequestUsesDestinationPrecision() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateToAmount(3) }
        XCTAssertEqual(params.amount, "30000")
        XCTAssertEqual(params.swapVariant, .desiredOutput)
    }

    func testMatchingQuoteUpdatesDisplayedOutputAndDetails() throws {
        let fixture = try quoted()
        XCTAssertEqual(fixture.view.toInputs.last.flatMap { $0 }?.decimalAmount, 3)
        XCTAssertEqual(fixture.view.details.last.flatMap { $0 }?.route, "AAA->XOR->BBB")
        XCTAssertEqual(fixture.view.variants.last, .desiredInput)
    }

    func testDesiredInputFeeCallUsesSourceAmountAndMinimumDestinationAmount() throws {
        let fixture = try quoted()
        let fee = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(fee.amount.desired, 2000)
        XCTAssertEqual(fee.amount.slip, 29850)
        XCTAssertEqual(fee.variant, .desiredInput)
    }

    func testDesiredOutputFeeCallUsesDestinationAmountAndMaximumSourceAmount() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateToAmount(3) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "2000")], params: params, errors: [])
        flush()
        XCTAssertEqual(fixture.view.fromInputs.last.flatMap { $0 }?.decimalAmount, 2)
        let fee = try XCTUnwrap(fixture.interactor.fees.last)
        XCTAssertEqual(fee.amount.desired, 30000)
        XCTAssertEqual(fee.amount.slip, 2010)
        XCTAssertEqual(fee.variant, .desiredOutput)
    }

    func testPreviousInputResponseCannotRestoreInvalidatedDetails() throws {
        let fixture = try prepared()
        let old = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.updateFromAmount(4)
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: old, errors: [])
        flush()
        XCTAssertNil(fixture.view.details.last.flatMap { $0 })
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testAssetReplacementRejectsPreviousPairResponse() throws {
        let fixture = try prepared()
        let old = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.assetSelection(didCompleteWith: fixture.data.native, contextTag: 1)
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: old, errors: [])
        flush()
        XCTAssertNil(fixture.view.details.last.flatMap { $0 })
    }

    func testPreviewUsesExactlyDisplayedAssetsAndAmounts() throws {
        let fixture = try quoted()
        fixture.presenter.didTapPreviewButton()
        let preview = try XCTUnwrap(fixture.router.previews.last)
        XCTAssertEqual(preview.swapFromChainAsset, fixture.data.from)
        XCTAssertEqual(preview.swapToChainAsset, fixture.data.toAsset)
        XCTAssertEqual(preview.fromAmount, 2)
        XCTAssertEqual(preview.toAmount, 3)
        XCTAssertEqual(preview.minMaxValue, Decimal(string: "2.985"))
        XCTAssertEqual(preview.wallet.metaId, fixture.data.wallet.metaId)
    }

    func testRepeatedPreviewDoesNotPresentDuplicateConfirmation() throws {
        let fixture = try quoted()
        fixture.presenter.didTapPreviewButton()
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.count, 1)
    }

    func testFeeFailureInvalidatesPreviouslyPreparedPreview() throws {
        let fixture = try quoted()
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testFailedEstimateStopsLoadingAndOnlyAnExplicitPreviewRetriesIt() throws {
        let fixture = try quoted()
        let previous = fixture.interactor.fees.count
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        flush()
        XCTAssertEqual(fixture.view.presentedText.count, 1)
        XCTAssertTrue(fixture.view.presentedText.last?.contains("SORA-FEE · DEX 0") == true)
        XCTAssertEqual(fixture.view.loading.last, false)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.interactor.fees.count, previous + 1)
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        flush()
        XCTAssertEqual(fixture.view.loading.last, false)
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.count, 1)
    }

    func testFailedEstimateAfterChangingSlippageDoesNotLeavePreviewSpinning() throws {
        let fixture = try quoted()
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.presenter.didReceive(market: .smart, slippadgeTolerance: 1)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        flush()
        XCTAssertEqual(fixture.view.loading.last, false)
        XCTAssertEqual(fixture.view.presentedText.count, 2)
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testXorOutputCanSupplementAnActualBalanceButCannotReplaceAMissingRead() throws {
        for missing in [false, true] {
            let fixture = try prepared()
            fixture.presenter.assetSelection(didCompleteWith: fixture.data.native, contextTag: 1)
            if missing {
                fixture.presenter.didReceiveAccountInfo(result: .failure(URLError(.timedOut)), for: fixture.data.native)
            } else {
                let info = AccountInfo(ethBalance: 60)
                fixture.presenter.didReceiveAccountInfo(result: .success(info), for: fixture.data.native)
            }
            let request = try nextQuote(fixture) { fixture.presenter.updateFromAmount(1) }
            fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "60")], params: request, errors: [])
            fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
            fixture.presenter.didTapPreviewButton()
            XCTAssertEqual(fixture.router.previews.count, missing ? 0 : 1)
            if missing {
                XCTAssertTrue(fixture.view.presentedText.last?.contains("SORA-BALANCE-READ") == true)
            }
        }
    }

    func testBackgroundProbeAndPartialQuoteFailureDoNotInterruptTheUser() throws {
        let fixture = try prepared()
        fixture.presenter.didReceiveFee(result: .failure(URLError(.notConnectedToInternet)))
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues(
            [fixture.data.quote(amount: "30000")], params: params, errors: [URLError(.timedOut)]
        )
        flush()
        XCTAssertTrue(fixture.view.presentedText.isEmpty)
        XCTAssertNotNil(fixture.view.details.last.flatMap { $0 })
    }

    func testPreviewExplainsMissingXorAndCannotUseAnUnavailableBalance() throws {
        let fixture = try prepared()
        fixture.presenter.didReceiveAccountInfo(result: .success(nil), for: fixture.data.native)
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: params, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.view.presentedText.last?.contains("SORA-XOR · DEX 0") == true)
        XCTAssertTrue(fixture.router.previews.isEmpty)
        fixture.presenter.didReceiveAccountInfo(result: .failure(URLError(.timedOut)), for: fixture.data.from)
        XCTAssertTrue(fixture.view.presentedText.last?.contains("SORA-BALANCE-READ") == true)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testMissingSettingsInvalidatePreviouslyPreparedPreview() throws {
        let fixture = try quoted()
        fixture.presenter.didReceiveSettings(settings: nil)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testQuoteErrorClearsInputAndExplainsUnavailableQuote() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([], params: params, errors: [URLError(.timedOut)])
        flush()
        XCTAssertNil(fixture.view.details.last.flatMap { $0 })
        XCTAssertEqual(fixture.view.fromInputs.last.flatMap { $0 }?.decimalAmount ?? 0, 0)
        XCTAssertEqual(fixture.view.presentedText.count, 1)
        XCTAssertTrue(fixture.view.presentedText.last?.contains("SORA-QUOTE") == true)
        XCTAssertEqual(fixture.view.loading.last, false)
    }

    func testCompletedConfirmationClearsOldQuoteAndEnteredAmounts() throws {
        let fixture = try quoted()
        fixture.presenter.didTapPreviewButton()
        try XCTUnwrap(fixture.router.completions.last.flatMap { $0 })()
        flush()
        XCTAssertNil(fixture.view.details.last.flatMap { $0 })
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.count, 1)
    }

    func testDisabledRemoteSwitchPreventsPreviewEvenWithAValidQuote() throws {
        let fixture = try quoted()
        MultiChainFeaturePolicy.update(FeatureToggleConfig(
            pendulumCaseEnabled: false,
            nftEnabled: true,
            polkaswapMutationsEnabled: false
        ))
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
        XCTAssertTrue(fixture.view.presentedText.last?.contains("Polkaswap actions paused") ?? false)
    }

    func testNewQuoteWaitsForItsOwnFeeEstimate() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: params, errors: [])
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    func testCurrentQuoteFeeMakesConfirmationAvailable() throws {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: params, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        flush()
        fixture.presenter.didTapPreviewButton()
        XCTAssertEqual(fixture.router.previews.count, 1)
    }

    private func prepared() throws -> PolkaswapPresenterFixture {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.balances()
        flush()
        return fixture
    }

    private func quoted() throws -> PolkaswapPresenterFixture {
        let fixture = try prepared()
        let params = try nextQuote(fixture) { fixture.presenter.updateFromAmount(2) }
        fixture.presenter.didReceiveSwapValues([fixture.data.quote(amount: "30000")], params: params, errors: [])
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        flush()
        return fixture
    }

    private func nextQuote(_ fixture: PolkaswapPresenterFixture, action: () -> Void) throws -> PolkaswapQuoteParams {
        let received = expectation(description: "Debounced quote request")
        var result: PolkaswapQuoteParams?
        fixture.interactor.onQuote = { params in result = params; received.fulfill() }
        action()
        wait(for: [received], timeout: 2)
        fixture.interactor.onQuote = nil
        return try XCTUnwrap(result)
    }

    private func flush() {
        let drained = expectation(description: "Queued UI updates")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
