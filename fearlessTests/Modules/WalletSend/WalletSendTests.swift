import Foundation
import UIKit
import XCTest
@testable import fearless

final class WalletSendTests: XCTestCase {
    func testInitialLocaleAlreadyHasRequiredActionAndNavigationText() {
        let view = SendViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.locale = Locale.current
        XCTAssertFalse((view.navigationTitleLabel.text ?? "").isEmpty)
        XCTAssertFalse(view.actionButton.imageWithTitleView?.title?.isEmpty ?? true)
        let recipientHint = FWAppearance.sendPresentationRestyled
            ? view.searchView.sendPlaceholderLabel.text : view.searchView.textField.attributedPlaceholder?.string
        XCTAssertFalse(recipientHint?.isEmpty ?? true)
        XCTAssertFalse((view.sendAllLabel.text ?? "").isEmpty)
    }

    func testLocalizationRefreshesNestedInputsAndActionText() {
        let view = SendViewLayout()
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.amountView.locale, view.locale)
        XCTAssertEqual(view.feeView.locale, view.locale)
        XCTAssertEqual(view.searchView.locale, view.locale)
        XCTAssertEqual(view.scamWarningView.locale, view.locale)
        XCTAssertFalse((view.navigationTitleLabel.text ?? "").isEmpty)
        view.locale = Locale(identifier: "en")
        XCTAssertEqual(view.navigationTitleLabel.text, R.string.localizable.sendFundTitle(preferredLanguages: ["en"]))
    }

    func testNetworkRebindingUpdatesNameEditabilityAndClearsOldIcon() {
        let view = SendViewLayout()
        view.selectNetworkView.iconView.image = UIImage()
        view.bind(selectNetworkviewModel: SelectNetworkViewModel(
            chainName: "Polkadot",
            iconViewModel: nil,
            canEdit: false
        ))
        XCTAssertEqual(view.selectNetworkView.subtitle, "Polkadot")
        XCTAssertTrue(view.selectNetworkView.actionView.isHidden)
        XCTAssertNil(view.selectNetworkView.iconView.image)
        view.bind(selectNetworkviewModel: SelectNetworkViewModel(chainName: "Ethereum", iconViewModel: nil))
        XCTAssertEqual(view.selectNetworkView.subtitle, "Ethereum")
        XCTAssertFalse(view.selectNetworkView.actionView.isHidden)
    }

    func testTipRequiresBothARequiredFlagAndBalance() {
        let view = SendViewLayout()
        let balance = BalanceViewModel(amount: "0.1 DOT", price: "$1")
        view.bind(tipViewModel: TipViewModel(balanceViewModel: balance, tipRequired: true))
        XCTAssertFalse(view.tipView.isHidden)
        view.bind(tipViewModel: TipViewModel(balanceViewModel: balance, tipRequired: false))
        XCTAssertTrue(view.tipView.isHidden)
        view.bind(tipViewModel: TipViewModel(balanceViewModel: nil, tipRequired: true))
        XCTAssertTrue(view.tipView.isHidden)
        view.bind(tipViewModel: nil)
        XCTAssertTrue(view.tipView.isHidden)
    }

    func testRecipientAndScamStateCanBeReplacedAndCleared() {
        let view = SendViewLayout()
        view.bind(viewModel: RecipientViewModel(address: "first", icon: nil, isValid: true, canEditing: false))
        XCTAssertEqual(view.searchView.textField.text, "first")
        view.bind(viewModel: RecipientViewModel(address: "second", icon: nil, isValid: false, canEditing: true))
        XCTAssertEqual(view.searchView.textField.text, "second")
        view.bind(scamInfo: ScamInfo(name: "Reported", address: "second", type: .scam, subtype: "phishing"))
        XCTAssertFalse(view.scamWarningView.isHidden)
        view.bind(scamInfo: nil)
        XCTAssertTrue(view.scamWarningView.isHidden)
        XCTAssertEqual(view.searchView.textField.text, "second")
        view.bind(recipientAddress: "")
        XCTAssertTrue((view.searchView.textField.text ?? "").isEmpty)
    }

    func testSendAllVisibilityRoundTripsWithoutDroppingRecipientOrAmountControls() {
        let view = SendViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        XCTAssertTrue(view.sendAllContainerView.isHidden)
        view.switchEnableSendAllVisibility(isVisible: true)
        view.layoutIfNeeded()
        XCTAssertFalse(view.sendAllContainerView.isHidden)
        XCTAssertTrue(view.contentView.stackView.arrangedSubviews.contains(view.searchView))
        XCTAssertTrue(view.contentView.stackView.arrangedSubviews.contains(view.amountView))
        XCTAssertTrue(view.contentView.stackView.arrangedSubviews.contains(view.crossNetworkButton))
        XCTAssertEqual(view.crossNetworkButton.accessibilityIdentifier, "send.transferNetworks")
        XCTAssertGreaterThan(view.actionButton.frame.height, 0)
        // The restyled form has Scan beside Paste under the address, so History keeps the row to itself.
        let restyled = FWAppearance.sendPresentationRestyled
        XCTAssertEqual(
            view.optionsStackView.arrangedSubviews, restyled ? [view.historyButton] : [view.scanButton, view.historyButton]
        )
        XCTAssertEqual(view.scanButton.isDescendant(of: view.searchView), restyled)
        view.switchEnableSendAllVisibility(isVisible: false)
        XCTAssertTrue(view.sendAllContainerView.isHidden)
    }
}
