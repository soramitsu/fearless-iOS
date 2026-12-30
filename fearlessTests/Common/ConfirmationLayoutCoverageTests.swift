import SSFModels
import UIKit
import XCTest
@testable import fearless

final class ConfirmationLayoutCoverageTests: XCTestCase {
    func testSwapDetailsBindDistinctAmountStatusAccountFeeAndHash() throws {
        let view = SwapTransactionDetailViewLayout()
        view.bind(viewModel: swapModel())
        XCTAssertEqual(view.amountsLabel.attributedText?.string, "2 XOR → 1 DAI")
        XCTAssertEqual(view.statusView.valueTop.attributedText?.string, "Success")
        XCTAssertEqual(view.fromView.valueTop.text, "Wallet")
        XCTAssertEqual(view.fromView.valueBottom.text, "Alice")
        XCTAssertEqual(view.networkFeeView.valueTop.text, "0.01 XOR")
        XCTAssertEqual(view.networkFeeView.valueBottom.text, "$0.02")
        XCTAssertEqual(view.dateView.valueTop.text, "Today")
        let hash = try XCTUnwrap(view.infoViewsStackView.arrangedSubviews.first as? TitleValueView)
        XCTAssertTrue(hash.valueLabel.attributedText?.string.hasPrefix("0x123") == true)
        XCTAssertTrue(hash.valueLabel.isUserInteractionEnabled)
        XCTAssertEqual(hash.valueLabel.gestureRecognizers?.count, 1)
    }

    func testSwapDetailsRebindReplacesHashWithoutAddingRecognizers() throws {
        let view = SwapTransactionDetailViewLayout()
        for hash in ["0x123", "0x456"] {
            view.bind(viewModel: swapModel(hash: hash))
        }
        let row = try XCTUnwrap(view.infoViewsStackView.arrangedSubviews.first as? TitleValueView)
        XCTAssertTrue(row.valueLabel.attributedText?.string.hasPrefix("0x456") == true)
        XCTAssertFalse(row.valueLabel.attributedText?.string.contains("0x123") == true)
        XCTAssertEqual(row.valueLabel.gestureRecognizers?.count, 1)
    }

    func testSwapScrollableContentEndsAboveActionButtons() {
        let view = SwapTransactionDetailViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.bind(viewModel: swapModel())
        view.layoutIfNeeded()
        XCTAssertLessThanOrEqual(view.contentView.frame.maxY, view.shareButton.frame.minY)
    }

    func testSwapCloseButtonKeepsTrailingTouchInset() {
        let view = SwapTransactionDetailViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.layoutIfNeeded()
        XCTAssertEqual(
            view.navigationViewContainer.bounds.maxX - view.closeButton.frame.maxX,
            UIConstants.bigOffset,
            accuracy: 0.1
        )
        XCTAssertEqual(view.closeButton.layer.cornerRadius, view.closeButton.bounds.height / 2)
    }

    func testSwapExplorerAbsenceHidesBothExternalActions() {
        let view = SwapTransactionDetailViewLayout()
        view.updateState(for: nil)
        XCTAssertTrue(view.shareButton.isHidden)
        XCTAssertTrue(view.subscanButton.isHidden)
    }

    func testSwapLocaleUpdatesLabelsWithoutResettingValues() {
        let view = SwapTransactionDetailViewLayout()
        view.bind(viewModel: swapModel())
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.titleLabel.text, R.string.localizable.commonPreview(preferredLanguages: ["ja"]))
        XCTAssertEqual(
            view.fromView.titleLabel.text,
            R.string.localizable.commonAccount(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(view.fromView.valueBottom.text, "Alice")
        XCTAssertEqual(
            view.shareButton.imageWithTitleView?.title,
            R.string.localizable.commonShare(preferredLanguages: ["ja"])
        )
    }

    func testPayoutRowIsInsertedOnlyOnceImmediatelyAfterRewardDestination() throws {
        let view = SelectValidatorsConfirmViewLayout()
        view.addPayoutAccountIfNeeded()
        let payout = try XCTUnwrap(view.payoutAccountView)
        view.addPayoutAccountIfNeeded()
        XCTAssertTrue(view.payoutAccountView === payout)
        let rows = view.infoStackView.arrangedSubviews
        let rewardIndex = try XCTUnwrap(rows.firstIndex(of: view.rewardDestinationView))
        XCTAssertTrue(rows[rewardIndex + 1] === payout)
        XCTAssertEqual(rows.filter { $0 === payout }.count, 1)
    }

    func testPayoutRowRemovalIsIdempotentAndAllowsNewAccountRow() throws {
        let view = SelectValidatorsConfirmViewLayout()
        view.addPayoutAccountIfNeeded()
        let original = try XCTUnwrap(view.payoutAccountView)
        view.removePayoutAccountIfNeeded()
        view.removePayoutAccountIfNeeded()
        XCTAssertNil(view.payoutAccountView)
        XCTAssertNil(original.superview)
        view.addPayoutAccountIfNeeded()
        XCTAssertFalse(view.payoutAccountView === original)
    }

    func testHintReplacementPreservesOrderAndRemovesPreviousHints() throws {
        let view = SelectValidatorsConfirmViewLayout()
        view.setHints([TitleIconViewModel(title: "First", icon: nil),
                       TitleIconViewModel(title: "Second", icon: nil)])
        let old = view.hintViews
        XCTAssertEqual(old.compactMap { ($0 as? IconDetailsView)?.detailsLabel.text }, ["First", "Second"])
        let rows = view.infoStackView.arrangedSubviews
        let validatorsIndex = try XCTUnwrap(rows.firstIndex(of: view.validatorsView))
        XCTAssertTrue(rows[validatorsIndex + 1] === old[0])
        XCTAssertTrue(rows[validatorsIndex + 2] === old[1])
        view.setHints([TitleIconViewModel(title: "Replacement", icon: nil)])
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
        XCTAssertEqual(view.hintViews.count, 1)
        view.setHints([])
        XCTAssertTrue(view.hintViews.isEmpty)
    }

    private func swapModel(hash: String = "0x123") -> SwapTransactionViewModel {
        SwapTransactionViewModel(
            doubleImageViewViewModel: PolkaswapDoubleSymbolViewModel(
                leftViewModel: nil,
                rightViewModel: nil,
                leftShadowColor: nil,
                rightShadowColor: nil
            ),
            amountsText: NSAttributedString(string: "2 XOR → 1 DAI"),
            status: NSAttributedString(string: "Success"),
            walletName: "Wallet", address: "Alice", date: "Today",
            networkFee: BalanceViewModel(amount: "0.01 XOR", price: "$0.02"), txHash: hash
        )
    }
}
