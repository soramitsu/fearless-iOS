import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class NetworkFeeFooterViewTests: XCTestCase {
    func testDefaultConfirmationTitleFollowsLocale() {
        let view = NetworkFeeFooterView()
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            view.locale = locale
            XCTAssertEqual(
                view.actionButton.imageWithTitleView?.title,
                R.string.localizable.commonConfirm(preferredLanguages: locale.rLanguages)
            )
        }
    }

    func testCustomActionTitleIsReevaluatedAfterLocaleChange() {
        let view = NetworkFeeFooterView()
        view.locale = Locale(identifier: "en")
        view.actionTitle = LocalizableResource { $0.identifier == "ja" ? "送信" : "Send" }
        XCTAssertEqual(view.actionButton.imageWithTitleView?.title, "Send")
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.actionButton.imageWithTitleView?.title, "送信")
    }

    func testRemovingCustomActionRestoresLocalizedDefaultImmediately() {
        let view = NetworkFeeFooterView()
        view.locale = Locale(identifier: "ja")
        view.actionTitle = LocalizableResource { _ in "Custom" }
        view.actionTitle = nil
        XCTAssertEqual(
            view.actionButton.imageWithTitleView?.title,
            R.string.localizable.commonConfirm(preferredLanguages: ["ja"])
        )
    }

    func testFeeBindingReusesRowAndClearsBothAmountsWhileLoading() throws {
        let view = NetworkFeeFooterView()
        XCTAssertNil(view.networkFeeView)
        view.bindBalance(viewModel: BalanceViewModel(amount: "1 DOT", price: "$5"))
        let row = try XCTUnwrap(view.networkFeeView)
        XCTAssertEqual(row.tokenLabel.text, "1 DOT")
        XCTAssertEqual(row.fiatLabel?.text, "$5")
        XCTAssertFalse(row.activityIndicator.isAnimating)
        view.bindBalance(viewModel: nil)
        XCTAssertTrue(view.networkFeeView === row)
        XCTAssertNil(row.tokenLabel.text)
        XCTAssertNil(row.fiatLabel)
        XCTAssertTrue(row.activityIndicator.isAnimating)
        view.bindBalance(viewModel: BalanceViewModel(amount: "2 DOT", price: nil))
        XCTAssertTrue(view.networkFeeView === row)
        XCTAssertEqual(row.tokenLabel.text, "2 DOT")
        XCTAssertNil(row.fiatLabel)
        XCTAssertFalse(row.activityIndicator.isAnimating)
    }

    func testFeeRowInheritsCurrentLocaleAndTracksLaterChanges() throws {
        let view = NetworkFeeFooterView()
        view.locale = Locale(identifier: "ja")
        view.bindBalance(viewModel: nil)
        let row = try XCTUnwrap(view.networkFeeView)
        XCTAssertEqual(row.titleLabel.text, R.string.localizable.commonNetworkFee(preferredLanguages: ["ja"]))
        view.locale = Locale(identifier: "en")
        XCTAssertEqual(row.titleLabel.text, R.string.localizable.commonNetworkFee(preferredLanguages: ["en"]))
    }

    func testDurationResourceIsReevaluatedAfterLocaleChange() {
        let view = NetworkFeeFooterView()
        view.locale = Locale(identifier: "en")
        view.bindDuration(viewModel: LocalizableResource { locale in
            TitleWithSubtitleViewModel(
                title: locale.identifier == "ja" ? "時間" : "Duration",
                subtitle: locale.identifier == "ja" ? "2分" : "2 minutes"
            )
        })
        XCTAssertEqual(view.durationView?.titleLabel.text, "Duration")
        XCTAssertEqual(view.durationView?.valueLabel.text, "2 minutes")
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.durationView?.titleLabel.text, "時間")
        XCTAssertEqual(view.durationView?.valueLabel.text, "2分")
    }

    func testRebindingDurationReusesOneRowAndReplacesResource() throws {
        let view = NetworkFeeFooterView()
        view.bindDuration(viewModel: LocalizableResource { _ in
            TitleWithSubtitleViewModel(title: "Old", subtitle: "1")
        })
        let row = try XCTUnwrap(view.durationView)
        view.bindDuration(viewModel: LocalizableResource { locale in
            TitleWithSubtitleViewModel(title: locale.identifier, subtitle: "2")
        })
        XCTAssertTrue(view.durationView === row)
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(row.titleLabel.text, "ja")
        XCTAssertEqual(row.valueLabel.text, "2")
        let stack = try XCTUnwrap(row.superview as? UIStackView)
        XCTAssertEqual(stack.arrangedSubviews.filter { $0 === row }.count, 1)
    }

    func testOptionalRowsPrecedeActionRegardlessOfBindingOrder() throws {
        for feeFirst in [false, true] {
            let view = NetworkFeeFooterView()
            if feeFirst {
                view.bindBalance(viewModel: nil)
            }
            view.bindDuration(viewModel: LocalizableResource { _ in
                TitleWithSubtitleViewModel(title: "Duration", subtitle: "2 minutes")
            })
            if !feeFirst {
                view.bindBalance(viewModel: nil)
            }
            let stack = try XCTUnwrap(view.actionButton.superview as? UIStackView)
            let action = try XCTUnwrap(stack.arrangedSubviews.firstIndex(of: view.actionButton))
            let fee = try XCTUnwrap(view.networkFeeView)
            let duration = try XCTUnwrap(view.durationView)
            XCTAssertLessThan(try XCTUnwrap(stack.arrangedSubviews.firstIndex(of: fee)), action)
            XCTAssertLessThan(try XCTUnwrap(stack.arrangedSubviews.firstIndex(of: duration)), action)
        }
    }
}
