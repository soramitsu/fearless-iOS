import UIKit
import XCTest
@testable import fearless

final class WalletUtilityLayoutCoverageTests: XCTestCase {
    func testWalletActionsRemainNamedAcrossLocales() {
        let view = WalletOptionViewLayout()
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            view.locale = locale
            let buttons = [view.backupWalletButton, view.walletDetailsButton, view.changeWalletNameButton,
                           view.accountScoreButton, view.deleteWalletButton]
            XCTAssertTrue(buttons.allSatisfy { $0.imageWithTitleView?.title?.isEmpty == false })
            XCTAssertEqual(
                view.deleteWalletButton.imageWithTitleView?.title,
                R.string.localizable.walletOptionsDelete(preferredLanguages: locale.rLanguages)
            )
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
            view.layoutIfNeeded()
            XCTAssertTrue(buttons.allSatisfy { $0.frame.height >= 44 && $0.frame.width > 0 })
        }
    }

    func testNetworkManagementKeepsExactlyOneFilterSelected() {
        let view = NetworkManagmentViewLayout()
        let buttons = [view.allFilterButton, view.popularFilterButton, view.favouriteFilterButton]
        for (filter, selected) in [
            (NetworkManagmentFilter.all, 0),
            (.popular, 1),
            (.favourite, 2),
            (.chain("custom"), 0)
        ] {
            view.setSelected(filter: filter)
            XCTAssertEqual(buttons.map(\.isSelected), buttons.indices.map { $0 == selected })
        }
    }

    func testNetworkManagementLocalizesSearchWithoutChangingSelection() {
        let view = NetworkManagmentViewLayout()
        view.setSelected(filter: .favourite)
        view.locale = Locale(identifier: "ja")
        XCTAssertTrue(view.favouriteFilterButton.isSelected)
        XCTAssertEqual(
            view.searchTextField.textField.placeholder,
            R.string.localizable.commonSearch(preferredLanguages: ["ja"])
        )
        XCTAssertNotNil(view.keyboardAdoptableConstraint)
    }

    func testSelectedAllNetworksRetainsDeselectActionWhenLocaleChanges() {
        let view = MultiSelectNetworksViewLayout()
        view.locale = Locale(identifier: "en")
        view.handleSelectAllButton(allSelected: true)
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(
            view.selectAllButton.title(for: .normal),
            R.string.localizable.stakingCustomDeselectButtonTitle(preferredLanguages: ["ja"])
        )
    }

    func testNetworkSelectionTitleAndToggleUpdateIndependently() {
        let view = MultiSelectNetworksViewLayout()
        view.locale = Locale(identifier: "en")
        view.setTitle(text: "Selected: 3")
        view.handleSelectAllButton(allSelected: true)
        XCTAssertEqual(view.titleLabel.text, "Selected: 3")
        view.handleSelectAllButton(allSelected: false)
        XCTAssertEqual(
            view.selectAllButton.title(for: .normal),
            R.string.localizable.commonSelectAll(preferredLanguages: ["en"])
        )
        XCTAssertEqual(view.titleLabel.text, "Selected: 3")
    }

    func testRawTransactionContentPreservesWhitespaceAndClearsPreviousValue() {
        let view = RawDataViewLayout()
        view.locale = Locale(identifier: "en")
        view.set(text: "0x00\n  0x01")
        XCTAssertEqual(view.label.text, "0x00\n  0x01")
        view.set(text: "")
        XCTAssertEqual(view.label.text, "")
        XCTAssertEqual(
            view.closeButton.imageWithTitleView?.title,
            R.string.localizable.commonClose(preferredLanguages: ["en"])
        )
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(view.closeButton.frame.height, 44)
    }

    func testCurrencyPickerKeepsModalAndPushActionsVisibleAndLocalized() {
        for modal in [false, true] {
            let view = SelectCurrencyViewLayout(isModal: modal)
            view.locale = Locale(identifier: "ja")
            XCTAssertEqual(
                view.titleLabel.text,
                R.string.localizable.commonCurrency(preferredLanguages: ["ja"])
            )
            XCTAssertEqual(
                view.rightButton.title(for: .normal),
                R.string.localizable.commonDone(preferredLanguages: ["ja"])
            )
            XCTAssertNotNil(view.backButton.superview)
            XCTAssertNotNil(view.tableView.superview)
        }
    }

    func testFiltersUseCustomTitleAndLocalizedActions() {
        let view = FiltersViewLayout(screenTitle: "Networks")
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.navigationTitleLabel.text, "Networks")
        XCTAssertEqual(
            view.resetButton.title(for: .normal),
            R.string.localizable.commonReset(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(
            view.applyButton.imageWithTitleView?.title,
            R.string.localizable.commonApply(preferredLanguages: ["ja"])
        )
    }

    func testRepeatedMultiSelectionBindingDoesNotGrowSheetOrDuplicateApplyAction() {
        let view = FiltersViewLayout(screenTitle: nil)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.bind(viewModel: FiltersViewModel(sections: [], mode: .multiSelection))
        let firstHeight = view.frame.height
        view.bind(viewModel: FiltersViewModel(sections: [], mode: .multiSelection))
        XCTAssertEqual(view.frame.height, firstHeight)
        XCTAssertEqual(view.subviews.filter { $0 === view.applyButton }.count, 1)
    }

    func testSingleSelectionRestoresMultiSelectionResetAndApplyActions() {
        let view = FiltersViewLayout(screenTitle: nil)
        view.bind(viewModel: FiltersViewModel(sections: [], mode: .singleSelection))
        XCTAssertTrue(view.resetButton.isHidden)
        view.bind(viewModel: FiltersViewModel(sections: [], mode: .multiSelection))
        XCTAssertFalse(view.resetButton.isHidden)
        XCTAssertTrue(view.resetButton.isDescendant(of: view.navigationBar))
        XCTAssertNotNil(view.applyButton.superview)
    }

    func testReturningToSingleSelectionRemovesApplyActionAndReservedHeight() {
        let view = FiltersViewLayout(screenTitle: nil)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        for _ in 0 ..< 2 {
            view.bind(viewModel: FiltersViewModel(sections: [], mode: .multiSelection))
            XCTAssertGreaterThan(view.frame.height, 400)
            view.bind(viewModel: FiltersViewModel(sections: [], mode: .singleSelection))
            XCTAssertNil(view.applyButton.superview)
            XCTAssertEqual(view.frame.height, 400)
        }
    }

    func testWarningAlertRebindClearsAbsentTextAndIcon() {
        let view = WarningAlertViewLayout()
        view.bind(viewModel: WarningAlertConfig(
            title: "Warning",
            iconImage: UIImage(systemName: "exclamationmark"),
            text: "Details",
            buttonTitle: "Continue",
            blocksUi: false
        ))
        XCTAssertEqual(view.titleLabel.text, "Warning")
        XCTAssertEqual(view.textLabel.text, "Details")
        XCTAssertEqual(view.actionButton.imageWithTitleView?.title, "Continue")
        view.bind(viewModel: WarningAlertConfig(
            title: nil,
            iconImage: nil,
            text: nil,
            buttonTitle: nil,
            blocksUi: true
        ))
        XCTAssertNil(view.titleLabel.text)
        XCTAssertNil(view.textLabel.text)
        XCTAssertNil(view.warningIconImageView.image)
        XCTAssertNil(view.actionButton.imageWithTitleView?.title)
    }

    func testBalanceLocksKeepsStakingAndPoolRowsDistinctAndLocalized() {
        let view = BalanceLocksDetailViewLayout()
        view.locale = Locale(identifier: "en")
        XCTAssertEqual(
            view.stakingRedeemableRowView.titleLabel.text,
            view.poolsRedeemableRowView.titleLabel.text
        )
        XCTAssertEqual(
            view.poolsClaimableRowView.titleLabel.text,
            R.string.localizable.poolClaimableTitle(preferredLanguages: ["en"])
        )
        XCTAssertFalse(view.stakingRedeemableRowView === view.poolsRedeemableRowView)
        view.stakingRedeemableRowView.valueTop.text = "3 DOT"
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.stakingRedeemableRowView.valueTop.text, "3 DOT")
        XCTAssertEqual(
            view.totalView.titleLabel.text,
            R.string.localizable.commonTotal(preferredLanguages: ["ja"])
        )
    }
}
