import UIKit
import XCTest
@testable import fearless

final class CustomValidatorControllerStateTests: XCTestCase {
    func testSynchronousSetupResponseFindsConfiguredTableAndRendersItsRows() throws {
        let fixture = try CustomValidatorControllerFixture(initialModel: CustomValidatorControllerFixture.model())
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.presenter.setups, 1)
        XCTAssertEqual(fixture.table.numberOfSections, 1)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(try fixture.visibleCell().titleLabel.text, "Alice")
        XCTAssertEqual(fixture.view.title, "Select validators")
    }

    func testEmptyResultsDisplayNoninteractiveMessageAndNewDataDismissesIt() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [], selected: 0))
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
        let empty = try XCTUnwrap(fixture.view.viewForEmptyState as? ErrorStateView)
        XCTAssertFalse(empty.isUserInteractionEnabled)
        XCTAssertTrue(empty.retryButton.isHidden)
        XCTAssertEqual(empty.errorDescriptionLabel.text, R.string.localizable.customValidatorsEmptyMessage(
            preferredLanguages: ["en"]
        ))
        XCTAssertEqual(empty.errorTitleLabel.text, R.string.localizable.nftStubTitle(preferredLanguages: ["en"]))
        fixture.show()
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
        XCTAssertEqual(try fixture.visibleCell().titleLabel.text, "Alice")
    }

    func testEmptyParachainSectionDisplaysNoResultsInsteadOfBlankTable() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(
            sections: [CustomValidatorControllerFixture.section([], title: "")], selected: 0,
            limit: nil, proceedTitle: "Stake with selected", title: "Collators"
        ))
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 0)
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
        XCTAssertNotNil(fixture.view.viewForEmptyState as? ErrorStateView)
    }

    func testMultipleSectionsKeepTheirOwnRowCountsAndHeaderTitles() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [
            CustomValidatorControllerFixture.section([CustomValidatorControllerFixture.cell()], title: "Elected 1"),
            CustomValidatorControllerFixture.section([
                CustomValidatorControllerFixture.cell("b"), CustomValidatorControllerFixture.cell("c")
            ], title: "Waiting 2")
        ]))
        XCTAssertEqual(fixture.table.numberOfSections, 2)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 1), 2)
        for (index, title) in ["Elected 1", "Waiting 2"].enumerated() {
            let header = try XCTUnwrap(fixture.view.tableView(fixture.table, viewForHeaderInSection: index)
                as? YourValidatorListStatusSectionView)
            XCTAssertEqual(header.statusView.titleLabel.text, title)
            XCTAssertEqual(header.statusView.valueLabel.text, "")
        }
    }

    func testVisibleCellBindsCurrentAddressRiskFlagsRewardAndSelection() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [CustomValidatorControllerFixture.section([
            CustomValidatorControllerFixture.cell("5Unnamed", name: nil, selected: true, warning: true, error: true)
        ])]))
        let cell = try fixture.visibleCell()
        XCTAssertEqual(cell.titleLabel.text, "5Unnamed")
        XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(cell.detailsLabel.attributedText?.string, "APR 14.25%")
        XCTAssertEqual(cell.detailsAuxLabel.text, "123.000 DOT")
        XCTAssertFalse(cell.detailsAuxLabel.isHidden)
        XCTAssertEqual(cell.statusStackView.arrangedSubviews.count, 2)
        XCTAssertEqual(
            try CustomValidatorControllerFixture.imageData(cell.iconView.image),
            try CustomValidatorControllerFixture.imageData(R.image.iconListSelectionOn())
        )
    }

    func testReplacementSnapshotClearsPreviousRiskFlagsAndAuxiliaryAmount() throws {
        let fixture = try CustomValidatorControllerFixture()
        fixture.show(CustomValidatorControllerFixture.model(sections: [CustomValidatorControllerFixture.section([
            CustomValidatorControllerFixture.cell("old", name: nil, selected: true, warning: true, error: true)
        ])]))
        fixture.show(CustomValidatorControllerFixture.model(sections: [CustomValidatorControllerFixture.section([
            CustomValidatorControllerFixture.cell("new", name: "Bob", auxiliary: nil)
        ])]))
        let cell = try fixture.visibleCell()
        XCTAssertEqual(cell.titleLabel.text, "Bob")
        XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingTail)
        XCTAssertTrue(cell.statusStackView.arrangedSubviews.isEmpty)
        XCTAssertTrue(cell.detailsAuxLabel.isHidden)
        XCTAssertEqual(
            try CustomValidatorControllerFixture.imageData(cell.iconView.image),
            try CustomValidatorControllerFixture.imageData(R.image.iconListSelectionOff())
        )
    }

    func testIndexedReloadUpdatesTheManagedRowAndItsSelectionRoute() throws {
        let fixture = try CustomValidatorControllerFixture(); fixture.show()
        fixture.show(CustomValidatorControllerFixture.model(sections: [CustomValidatorControllerFixture.section([
            CustomValidatorControllerFixture.cell("replacement-account", name: "Replacement", selected: true)
        ])]), at: [0])
        XCTAssertEqual(try fixture.visibleCell().titleLabel.text, "Replacement")
        fixture.view.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.presenter.selections, ["replacement-account"])
    }

    func testScreenLocaleConfiguresSearchPlaceholderAndEmptyMessage() throws {
        let fixture = try CustomValidatorControllerFixture(language: "ja")
        XCTAssertEqual(
            fixture.view.rootView.searchTextField.textField.placeholder,
            R.string.localizable.stakingValidatorSearchPlaceholder(preferredLanguages: ["ja"])
        )
        fixture.show(CustomValidatorControllerFixture.model(sections: [], selected: 0))
        let empty = try XCTUnwrap(fixture.view.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(
            empty.errorDescriptionLabel.text,
            R.string.localizable.customValidatorsEmptyMessage(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(empty.errorTitleLabel.text, R.string.localizable.nftStubTitle(preferredLanguages: ["ja"]))
    }
}
