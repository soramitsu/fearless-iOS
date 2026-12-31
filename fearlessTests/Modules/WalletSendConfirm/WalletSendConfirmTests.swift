import XCTest
@testable import fearless

final class WalletSendConfirmTests: XCTestCase {
    func testTonUnknownOutcomeRecoveryAcceptsExactLowercaseHash() throws {
        let hash = String(repeating: "0123456789abcdef", count: 4)

        let recovery = try XCTUnwrap(
            TonUnknownOutcomeRecoveryModel(messageHashHex: hash)
        )

        XCTAssertEqual(recovery.messageHashHex, hash)
    }

    func testTonUnknownOutcomeRecoveryRejectsMalformedOrDisplaySpoofedHashes() {
        let malformedHashes = [
            "",
            String(repeating: "0", count: 63),
            String(repeating: "0", count: 65),
            String(repeating: "A", count: 64),
            String(repeating: "g", count: 64),
            String(repeating: "０", count: 64),
            String(repeating: "0", count: 63) + "\n",
            String(repeating: "0", count: 32) + "\u{200B}" + String(repeating: "0", count: 31)
        ]

        for hash in malformedHashes {
            XCTAssertNil(
                TonUnknownOutcomeRecoveryModel(messageHashHex: hash),
                hash.debugDescription
            )
        }
    }

    func testTonExactFeeFormatterPreservesTheNinthDecimalAcrossLocales() throws {
        let exactOneNanoton = try XCTUnwrap(Decimal(string: "0.000000001"))
        let exactNinthDigit = try XCTUnwrap(Decimal(string: "0.100000001"))
        let roundedNeighbor = try XCTUnwrap(Decimal(string: "0.1"))
        let locales = ["en_US", "id_ID", "ja_JP", "pt_PT", "ru_RU", "tr_TR", "vi_VN", "zh_Hans"]

        for identifier in locales {
            let formatter = NumberFormatter.formatter(
                for: .exactCrypto(fractionDigits: 9),
                locale: Locale(identifier: identifier)
            )
            let oneNanoton = try XCTUnwrap(
                formatter.string(from: NSDecimalNumber(decimal: exactOneNanoton))
            )
            let ninthDigit = try XCTUnwrap(
                formatter.string(from: NSDecimalNumber(decimal: exactNinthDigit))
            )
            let neighbor = try XCTUnwrap(
                formatter.string(from: NSDecimalNumber(decimal: roundedNeighbor))
            )

            XCTAssertNotEqual(oneNanoton, formatter.string(from: 0), identifier)
            XCTAssertNotEqual(ninthDigit, neighbor, identifier)
            XCTAssertEqual(
                formatter.number(from: oneNanoton)?.decimalValue,
                exactOneNanoton,
                identifier
            )
            XCTAssertEqual(
                formatter.number(from: ninthDigit)?.decimalValue,
                exactNinthDigit,
                identifier
            )
        }
    }
}

final class WalletSendConfirmLayoutTests: XCTestCase {
    func testInitialLocaleIncludesActionAndTransactionFieldTitles() {
        let view = WalletSendConfirmViewLayout()
        XCTAssertFalse(view.confirmButton.imageWithTitleView?.title?.isEmpty ?? true)
        for field in [view.senderView, view.receiverView, view.amountView, view.feeView, view.tipView] {
            XCTAssertFalse(field.titleLabel.text?.isEmpty ?? true)
        }
    }

    func testConfirmationBindsExactAmountsAddressesAndOptionalWarnings() {
        let view = WalletSendConfirmViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        for visible in [true, false, true] {
            view.bind(confirmViewModel: model(tip: visible, warning: visible))
            view.layoutIfNeeded()
            let expectedTitle = FWAppearance.sendPresentationRestyled
                ? R.string.localizable.sendConfirmAmountTitle("12 DOT", preferredLanguages: view.locale.rLanguages)
                : "12 DOT"
            XCTAssertEqual(view.amountLabel.attributedText?.string, expectedTitle)
            XCTAssertEqual(view.senderView.valueTop.text, "Wallet")
            XCTAssertEqual(view.senderView.valueBottom.text, "sender")
            XCTAssertEqual(view.receiverView.valueTop.text, "receiver")
            XCTAssertEqual(view.amountView.valueTop.text, "12 DOT")
            XCTAssertEqual(view.amountView.valueBottom.text, "$60")
            XCTAssertEqual(view.feeView.valueTop.text, "0.1 DOT")
            XCTAssertEqual(view.feeView.valueBottom.text, "$0.50")
            XCTAssertEqual(view.tipView.valueTop.text, "0.01 DOT")
            XCTAssertEqual(view.tipView.valueBottom.text, "$0.05")
            XCTAssertEqual(view.tipView.isHidden, !visible)
            XCTAssertEqual(view.receiverWarningButton.isHidden, !visible)
            XCTAssertGreaterThan(view.confirmButton.frame.height, 0)
        }
    }

    func testLocaleChangesRefreshActionAndFeeTitleWithoutChangingAmounts() {
        let view = WalletSendConfirmViewLayout()
        view.bind(confirmViewModel: model())
        for locale in [Locale(identifier: "ja"), Locale(identifier: "en")] {
            view.locale = locale
            XCTAssertEqual(
                view.confirmButton.imageWithTitleView?.title,
                R.string.localizable.commonConfirm(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(
                view.feeView.titleLabel.text,
                R.string.localizable.commonNetworkFee(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(view.amountView.valueTop.text, "12 DOT")
        }
    }

    private func model(tip: Bool = false, warning: Bool = false) -> WalletSendConfirmViewModel {
        WalletSendConfirmViewModel(
            networkName: "Polkadot", networkIsTestnet: false, networkIcon: nil,
            amountAttributedString: NSAttributedString(string: "12 DOT"),
            amountString: "12 DOT",
            senderNameString: "Wallet",
            senderAddressString: "sender",
            receiverAddressString: "receiver",
            priceString: "$60",
            feeAmountString: "0.1 DOT",
            feePriceString: "$0.50",
            tipRequired: tip,
            tipAmountString: "0.01 DOT",
            tipPriceString: "$0.05",
            showWarning: warning,
            symbolViewModel: SymbolViewModel(symbolViewModel: nil, shadowColor: nil)
        )
    }
}
