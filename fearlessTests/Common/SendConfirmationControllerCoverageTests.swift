import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class SendConfirmationControllerCoverageTests: XCTestCase {
    func testLoadConnectsPresenterExactlyOnce() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.setups, 1)
    }

    func testConfirmationBackAndScamControlsRouteToPresenter() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.rootView.confirmButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.receiverWarningButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.confirms, 1)
        XCTAssertEqual(fixture.output.backs, 1)
        XCTAssertEqual(fixture.output.warnings, 1)
    }

    func testLoadingPreventsTouchInteractionAndCompletionRestoresIt() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.didReceive(isLoading: true)
        XCTAssertFalse(fixture.view.rootView.confirmButton.isUserInteractionEnabled)
        fixture.view.didReceive(isLoading: false)
        XCTAssertTrue(fixture.view.rootView.confirmButton.isUserInteractionEnabled)
        XCTAssertTrue(fixture.view.rootView.confirmButton.isEnabled)
    }

    func testInitialLocalizationUsesScreenLocale() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "en")
    }

    func testLocaleChangesUpdateTheExistingConfirmationScreen() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        fixture.view.applyLocalization()
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "ja")
        XCTAssertEqual(
            fixture.view.rootView.confirmButton.imageWithTitleView?.title,
            R.string.localizable.commonConfirm(preferredLanguages: ["ja"])
        )
    }

    func testLocaleUpdateBeforeLoadingDoesNotCreateTheView() throws {
        let fixture = try makeFixture()
        fixture.view.applyLocalization()
        XCTAssertFalse(fixture.view.isViewLoaded)
        XCTAssertEqual(fixture.output.setups, 0)
    }

    func testLoadedModelReachesAmountFeeAndRecipientFields() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.didReceive(state: .loaded(model(amount: "12 TOK", tip: true)))
        XCTAssertEqual(fixture.view.rootView.amountView.valueTop.text, "12 TOK")
        XCTAssertEqual(fixture.view.rootView.feeView.valueTop.text, "1 NAT")
        XCTAssertEqual(fixture.view.rootView.receiverView.valueTop.text, "recipient")
        XCTAssertFalse(fixture.view.rootView.tipView.isHidden)
    }

    func testReplacementModelRemovesOptionalTipAndScamWarning() throws {
        let fixture = try makeFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.didReceive(state: .loaded(model(amount: "12 TOK", tip: true)))
        fixture.view.didReceive(state: .loaded(model(amount: "2 TOK", tip: false)))
        XCTAssertEqual(fixture.view.rootView.amountView.valueTop.text, "2 TOK")
        XCTAssertTrue(fixture.view.rootView.tipView.isHidden)
        XCTAssertTrue(fixture.view.rootView.receiverWarningButton.isHidden)
    }

    private func model(amount: String, tip: Bool) -> WalletSendConfirmViewModel {
        WalletSendConfirmViewModel(
            networkName: "Polkadot", networkIsTestnet: false, networkIcon: nil,
            amountAttributedString: NSAttributedString(string: amount), amountString: amount,
            senderNameString: "Wallet", senderAddressString: "sender", receiverAddressString: "recipient",
            priceString: "$1", feeAmountString: "1 NAT", feePriceString: "$2", tipRequired: tip,
            tipAmountString: tip ? "0.1 NAT" : "", tipPriceString: tip ? "$0.2" : "", showWarning: tip,
            symbolViewModel: SymbolViewModel(symbolViewModel: nil, shadowColor: nil)
        )
    }

    private func makeFixture() throws
        -> (view: WalletSendConfirmViewController, output: SendConfirmControllerOutput) {
        let output = SendConfirmControllerOutput()
        let view = WalletSendConfirmViewController(
            presenter: output,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        return (view, output)
    }
}

final class SendConfirmControllerOutput: WalletSendConfirmPresenterProtocol {
    var setups = 0
    var confirms = 0
    var backs = 0
    var warnings = 0
    func setup() {
        setups += 1
    }

    func didTapConfirmButton() {
        confirms += 1
    }

    func didTapBackButton() {
        backs += 1
    }

    func didTapScamWarningButton() {
        warnings += 1
    }
}
