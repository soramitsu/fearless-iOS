import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
final class FeePresentationContractTests: XCTestCase {
    func testSingleTitleKeepsTheExactEstimatedAmount() {
        let view = makeView(); view.bind(viewModel: model(details: "0.000001 TOK"))
        XCTAssertEqual(view.titleLabel.text, "Network fee 0.000001 TOK")
        XCTAssertNil(view.detailsLabel)
    }

    func testMissingFeeDoesNotAppendWhitespaceOrInventZero() {
        let view = makeView(); view.bind(viewModel: model(details: ""))
        XCTAssertEqual(view.titleLabel.text, "Network fee")
        XCTAssertNil(view.detailsLabel)
    }

    func testSeparateDetailsKeepTheAmountDistinctFromTheLabel() {
        let view = makeView(separated: true); view.bind(viewModel: model())
        XCTAssertEqual(view.titleLabel.text, "Network fee")
        XCTAssertEqual(view.detailsLabel?.text, "1.25 TOK")
    }

    func testSwitchingDisplayStyleRebindsTheCurrentFeeWithoutANewEstimate() {
        let view = makeView(); view.bind(viewModel: model())
        view.displayType = .separatedDetails
        XCTAssertEqual(view.titleLabel.text, "Network fee"); XCTAssertEqual(view.detailsLabel?.text, "1.25 TOK")
        view.displayType = .singleTitle
        XCTAssertEqual(view.titleLabel.text, "Network fee 1.25 TOK"); XCTAssertNil(view.detailsLabel)
    }

    func testLoadingHidesThePreviousSeparateAmountUntilTheEstimateCompletes() {
        let view = makeView(separated: true); view.bind(viewModel: model(loading: true))
        XCTAssertTrue(view.activityIndicator.isAnimating); XCTAssertEqual(view.detailsLabel?.isHidden, true)
        view.bind(viewModel: model(details: "2.5 TOK"))
        XCTAssertFalse(view.activityIndicator.isAnimating); XCTAssertEqual(view.detailsLabel?.isHidden, false)
        XCTAssertEqual(view.detailsLabel?.text, "2.5 TOK")
    }

    func testRemovingDetailsDetachesTheStaleLabel() throws {
        let view = makeView(separated: true); view.bind(viewModel: model())
        let previous = try XCTUnwrap(view.detailsLabel)
        view.bind(viewModel: model(details: ""))
        XCTAssertNil(view.detailsLabel); XCTAssertNil(previous.superview)
    }

    func testRemovingEditingPermissionDetachesTheIndicator() throws {
        let view = makeView(); view.bind(viewModel: model(editing: true))
        let previous = try XCTUnwrap(view.editingIconImageView)
        view.bind(viewModel: model())
        XCTAssertNil(view.editingIconImageView); XCTAssertNil(previous.superview)
    }

    func testRepeatedEstimatesDoNotAccumulateLabelsOrEditIndicators() throws {
        let view = makeView(separated: true); view.bind(viewModel: model(editing: true))
        let label = try XCTUnwrap(view.detailsLabel); let icon = try XCTUnwrap(view.editingIconImageView)
        let count = view.subviews.count
        view.bind(viewModel: model(details: "3 TOK", editing: true))
        XCTAssertTrue(view.detailsLabel === label); XCTAssertTrue(view.editingIconImageView === icon)
        XCTAssertEqual(view.subviews.count, count); XCTAssertEqual(label.text, "3 TOK")
    }

    func testStyleConfiguredBeforeBindingAppliesToTheNewDetailsLabel() {
        let view = makeView(separated: true); let font = UIFont.systemFont(ofSize: 27)
        view.detailsFont = font; view.detailsColor = .magenta
        view.bind(viewModel: model())
        XCTAssertEqual(view.detailsLabel?.font, font); XCTAssertEqual(view.detailsLabel?.textColor, .magenta)
    }

    func testStyleChangesUpdateTheExistingDetailsLabel() {
        let view = makeView(separated: true); view.bind(viewModel: model())
        let font = UIFont.systemFont(ofSize: 22); view.detailsFont = font; view.detailsColor = .cyan
        XCTAssertEqual(view.detailsLabel?.font, font); XCTAssertEqual(view.detailsLabel?.textColor, .cyan)
    }

    func testEditingIconCanBeReplacedWhileTheFeeRemainsEditable() throws {
        let view = makeView(); let first = UIImage(systemName: "pencil"); let second = UIImage(systemName: "square.and.pencil")
        view.editIndicatorIcon = try XCTUnwrap(first); view.bind(viewModel: model(editing: true))
        XCTAssertTrue(view.editingIconImageView?.image === first)
        view.editIndicatorIcon = try XCTUnwrap(second)
        XCTAssertTrue(view.editingIconImageView?.image === second)
    }

    func testSingleTitleAndSeparateDetailsKeepTheirEditingSpacing() throws {
        for separated in [false, true] {
            let view = makeView(separated: separated); view.editIndicatorIcon = try XCTUnwrap(UIImage(systemName: "pencil"))
            view.bind(viewModel: model(editing: true)); view.layoutIfNeeded()
            let icon = try XCTUnwrap(view.editingIconImageView)
            XCTAssertLessThanOrEqual(view.titleLabel.frame.maxX + view.horizontalSpacing, icon.frame.minX + 0.01)
            if let details = view.detailsLabel {
                XCTAssertLessThanOrEqual(view.titleLabel.frame.maxX + view.horizontalSpacing, details.frame.minX + 0.01)
                XCTAssertLessThanOrEqual(details.frame.maxX + view.horizontalSpacing, icon.frame.minX + 0.01)
            }
        }
    }

    func testInsetsKeepContentInsideTheFeeRow() throws {
        let view = makeView(separated: true); view.contentInsets = UIEdgeInsets(top: 7, left: 13, bottom: 3, right: 17)
        view.bind(viewModel: model()); view.layoutIfNeeded(); let details = try XCTUnwrap(view.detailsLabel)
        XCTAssertEqual(view.titleLabel.frame.minX, 13)
        XCTAssertEqual(details.frame.maxX, view.bounds.width - 17, accuracy: 0.01)
        XCTAssertEqual(details.frame.midY, view.bounds.midY + 2, accuracy: 0.01)
        XCTAssertEqual(view.borderedView.frame, view.bounds)
    }

    func testVerticalInsetsIncreaseTheIntrinsicHeightWithoutChangingWidthPolicy() {
        let view = makeView(); view.bind(viewModel: model()); let previous = view.intrinsicContentSize
        view.contentInsets = UIEdgeInsets(top: 7, left: 11, bottom: 5, right: 13)
        XCTAssertEqual(view.intrinsicContentSize.height, previous.height + 12, accuracy: 0.01)
        XCTAssertEqual(view.intrinsicContentSize.width, UIView.noIntrinsicMetric)
    }

    func testLargeDetailsFontExpandsTheRowsIntrinsicHeight() {
        let view = makeView(separated: true); view.bind(viewModel: model()); let previous = view.intrinsicContentSize.height
        view.detailsFont = .systemFont(ofSize: 64)
        XCTAssertGreaterThan(view.intrinsicContentSize.height, previous)
        XCTAssertGreaterThanOrEqual(view.intrinsicContentSize.height, view.detailsLabel?.intrinsicContentSize.height ?? .infinity)
    }

    func testSeparateLoadingIndicatorRespectsTheTrailingInset() {
        let view = makeView(separated: true); view.contentInsets.right = 19
        view.bind(viewModel: model(loading: true)); view.layoutIfNeeded()
        XCTAssertEqual(view.activityIndicator.frame.maxX, view.bounds.width - 19, accuracy: 0.01)
    }

    func testLoadingIndicatorDoesNotOverlapTheEditingAffordance() throws {
        let view = makeView(separated: true); view.editIndicatorIcon = try XCTUnwrap(UIImage(systemName: "pencil"))
        view.bind(viewModel: model(loading: true, editing: true)); view.layoutIfNeeded()
        XCTAssertLessThanOrEqual(
            view.activityIndicator.frame.maxX + view.horizontalSpacing,
            try XCTUnwrap(view.editingIconImageView).frame.minX + 0.01
        )
    }

    func testSingleTitleLoadingIndicatorFollowsTheDisplayedLabel() {
        let view = makeView(); view.bind(viewModel: model(details: "", loading: true)); view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(
            view.activityIndicator.frame.minX,
            view.titleLabel.frame.minX + view.titleLabel.intrinsicContentSize.width
        )
    }

    func testRebindingAfterBeingAddedToAParentUpdatesLayout() {
        let parent = UIView(); let view = makeView(separated: true); parent.addSubview(view)
        view.bind(viewModel: model(details: "1 TOK")); view.layoutIfNeeded()
        let first = view.detailsLabel?.frame.width
        view.bind(viewModel: model(details: "123456789 TOK")); view.layoutIfNeeded()
        XCTAssertGreaterThan(view.detailsLabel?.frame.width ?? 0, first ?? .infinity)
    }

    func testLongLocalizedFeeNeverCreatesANegativeWidthTitleFrame() {
        let view = makeView(separated: true); view.frame.size.width = 100
        view.bind(viewModel: model(details: "12345678901234567890 VERYLONGTOKEN")); view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(view.titleLabel.frame.size.width, 0)
        XCTAssertGreaterThanOrEqual(view.detailsLabel?.frame.minX ?? -.infinity, 0)
    }

    private func makeView(separated: Bool = false) -> FeeView {
        let view = FeeView(frame: CGRect(x: 0, y: 0, width: 390, height: 70))
        view.displayType = separated ? .separatedDetails : .singleTitle
        view.detailsFont = .systemFont(ofSize: 17)
        view.setNeedsLayout()
        return view
    }

    private func model(details: String = "1.25 TOK", loading: Bool = false, editing: Bool = false) -> FeeViewModel {
        FeeViewModel(title: "Network fee", details: details, isLoading: loading, allowsEditing: editing)
    }
}
