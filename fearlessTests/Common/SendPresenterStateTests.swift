import BigInt
import UIKit
import XCTest
@testable import fearless

final class SendPresenterStateTests: XCTestCase {
    func testExtractedValidationCompletionKeepsLatestRecipientAndExactPlankAmount() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(10000)
        fixture.presenter.searchTextDidChanged("first")
        try fixture.presenter.updateAmount(XCTUnwrap(Decimal(string: "2.37")))
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.searchTextDidChanged("final")
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        let transfer = try XCTUnwrap(fixture.router.confirmations.last)
        XCTAssertEqual(transfer.amount, 237)
        XCTAssertEqual(transfer.receiverAddress, "final")
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testInitialAssetConnectsSubscriptionsAndNetwork() throws {
        let fixture = try SendPresenterFixture()
        flush()
        XCTAssertEqual(fixture.interactor.subscriptions, [fixture.asset])
        XCTAssertEqual(fixture.view.network?.chainName, "relay-a")
        XCTAssertTrue(fixture.view.accessoryVisible)
    }

    func testLoadedBalancePreservesAssetUnits() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1234)
        flush()
        XCTAssertEqual(fixture.view.assetModel?.symbol, "AAA")
        XCTAssertTrue(fixture.view.assetModel?.balance?.contains("12.34") == true)
    }

    func testNavigationActionsRouteThroughTheCurrentPresenter() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.didTapBackButton()
        fixture.presenter.didTapScanButton()
        fixture.presenter.didTapHistoryButton()
        fixture.presenter.didTapSelectAsset()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertEqual(fixture.router.scans, 1)
        XCTAssertEqual(fixture.router.histories, 1)
        XCTAssertEqual(fixture.router.assetSelections, 1)
    }

    func testNetworkSelectionUsesCurrentChainAndAvailableList() throws {
        let fixture = try SendPresenterFixture()
        fixture.interactor.availableChains = [fixture.asset.chain]
        fixture.presenter.didTapSelectNetwork()
        XCTAssertEqual(fixture.router.networkSelections, 1)
        XCTAssertEqual(fixture.router.selectedChain, fixture.asset.chain.chainId)
    }

    func testUnavailableNetworkListDoesNotOpenAnEmptySelector() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.didTapSelectNetwork()
        XCTAssertEqual(fixture.router.networkSelections, 0)
    }

    func testRecipientChangesBindAndFetchScamInformation() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.searchTextDidChanged("recipient-a")
        fixture.presenter.didSelect(address: "recipient-b")
        flush()
        XCTAssertEqual(fixture.view.recipient?.address, "recipient-b")
        XCTAssertEqual(fixture.interactor.scamAddresses, ["recipient-a", "recipient-b"])
    }

    func testClearingRecipientRemovesTheAddressUsedForValidation() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.searchTextDidChanged("previous-recipient")
        fixture.presenter.searchTextDidChanged("")
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.interactor.validationInputs.last.flatMap { $0 }?.isEmpty != false)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testClearingRecipientClearsItsVisibleModelAndScamBadge() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.searchTextDidChanged("previous-recipient")
        fixture.presenter.didReceive(scamInfo: ScamInfo(
            name: "Warning",
            address: "previous-recipient",
            type: .scam,
            subtype: "test"
        ))
        flush()
        fixture.presenter.searchTextDidChanged("")
        flush()
        XCTAssertEqual(fixture.view.recipient?.address, "")
        XCTAssertEqual(fixture.view.recipient?.isValid, false)
        XCTAssertNil(fixture.view.scam)
    }

    func testASecondRecipientDoesNotRetainTheFirstScamBadgeWhileLoading() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.searchTextDidChanged("first")
        fixture.presenter.didReceive(scamInfo: ScamInfo(
            name: "Warning",
            address: "first",
            type: .scam,
            subtype: "test"
        ))
        flush()
        fixture.presenter.searchTextDidChanged("second")
        flush()
        XCTAssertNil(fixture.view.scam)
    }

    func testSameAssetIdentifierOnAnotherChainUsesItsOwnSymbol() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        flush()
        let replacement = SendPresenterFixture.chainAsset(chainId: "relay-b", symbol: "BBB", precision: 4)
        fixture.presenter.assetSelection(didCompleteWith: replacement, contextTag: nil)
        fixture.loadBalance(123_400, for: replacement)
        flush()
        XCTAssertEqual(fixture.view.assetModel?.symbol, "BBB")
        XCTAssertEqual(fixture.view.inputModel?.symbol, "BBB")
        XCTAssertTrue(fixture.view.assetModel?.balance?.contains("12.34") == true)
    }

    func testAssetChangeDoesNotDisplayThePreviousBalanceAsTheNewAsset() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        flush()
        let replacement = SendPresenterFixture.chainAsset(chainId: "relay-b", symbol: "BBB", precision: 4)
        fixture.presenter.assetSelection(didCompleteWith: replacement, contextTag: nil)
        flush()
        XCTAssertNil(fixture.view.assetModel)
    }

    func testFeeFailureRemovesAStaleDisplayedQuote() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        flush()
        XCTAssertNotNil(fixture.view.feeModel)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.notConnectedToInternet)))
        flush()
        XCTAssertNil(fixture.view.feeModel)
        XCTAssertEqual(fixture.view.feeStops, 2)
    }

    func testFeeFailureCannotReuseTheOldQuoteForConfirmation() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didReceiveFee(result: .failure(URLError(.notConnectedToInternet)))
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testZeroAmountCannotOpenTransferConfirmation() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(0)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testValidTransferUsesAssetPrecisionAndRecipient() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(Decimal(string: "1.25") ?? 0)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        let call = try XCTUnwrap(fixture.router.confirmations.first)
        XCTAssertEqual(call.amount, 125)
        XCTAssertEqual(call.receiverAddress, "recipient")
    }

    func testMinimumBalanceFailureHidesPreviouslyEnabledSendAll() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.didReceiveMinimumBalance(result: .success(100))
        XCTAssertTrue(fixture.view.sendAllVisible)
        fixture.presenter.didReceiveMinimumBalance(result: .failure(URLError(.notConnectedToInternet)))
        XCTAssertFalse(fixture.view.sendAllVisible)
    }

    func testSendAllUsesBalanceAfterTheLatestFee() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didSwitchSendAll(true)
        flush()
        XCTAssertEqual(fixture.view.inputModel?.decimalAmount, 9)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        flush()
        XCTAssertEqual(fixture.view.inputModel?.decimalAmount, 8)
    }

    func testOutdatedAssetBalanceDoesNotOverwriteTheCurrentAsset() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        let other = SendPresenterFixture.chainAsset(chainId: "unrelated", symbol: "OTHER", precision: 2)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 9900)), for: other)
        flush()
        XCTAssertTrue(fixture.view.assetModel?.balance?.contains("10") == true)
        XCTAssertEqual(fixture.view.assetModel?.symbol, "AAA")
    }

    func testAmountInputClearsBalanceAndPriceWhenItsAssetIsRemoved() {
        let view = SelectableAmountInputView(type: .send)
        view.bind(viewModel: AssetBalanceViewModel(
            symbol: "OLD", balance: "123.45", fiatBalance: nil,
            price: "$7.89", iconViewModel: nil, selectable: true
        ))
        XCTAssertTrue(labels(in: view).contains { $0.contains("123.45") })
        view.bind(viewModel: nil)
        XCTAssertFalse(labels(in: view).contains { $0.contains("123.45") || $0.contains("7.89") })
        XCTAssertFalse(labels(in: view).contains("OLD"))
    }

    func testSendControllerForwardsClearedAssetToTheActualInput() throws {
        let fixture = try SendPresenterFixture()
        let controller = SendViewController(
            initialData: .chainAsset(fixture.asset), output: fixture.presenter,
            localizationManager: nil
        )
        controller.loadViewIfNeeded()
        flush()
        controller.didReceive(assetBalanceViewModel: AssetBalanceViewModel(
            symbol: "OLD", balance: "123.45", fiatBalance: nil,
            price: "$7.89", iconViewModel: nil, selectable: true
        ))
        controller.didReceive(assetBalanceViewModel: nil)
        XCTAssertFalse(labels(in: controller.rootView.amountView).contains {
            $0 == "OLD" || $0.contains("123.45") || $0.contains("7.89")
        })
    }

    func testAssetSelectionClearsTheOldBalanceOnTheRealSendScreen() throws {
        let fixture = try SendPresenterFixture()
        let controller = SendViewController(
            initialData: .chainAsset(fixture.asset), output: fixture.presenter,
            localizationManager: nil
        )
        controller.loadViewIfNeeded()
        fixture.loadBalance(12345)
        flush()
        XCTAssertTrue(labels(in: controller.rootView.amountView).contains { $0.contains("123.45") })
        let replacement = SendPresenterFixture.chainAsset(chainId: "relay-b", symbol: "BBB", precision: 4)
        fixture.presenter.assetSelection(didCompleteWith: replacement, contextTag: nil)
        flush()
        XCTAssertFalse(labels(in: controller.rootView.amountView).contains { $0.contains("123.45") })
    }

    private func labels(in view: UIView) -> [String] {
        (view as? UILabel).flatMap { $0.text }.map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }

    private func flush() {
        let drained = expectation(description: "Queued presenter bindings")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
