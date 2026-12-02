import UIKit
import XCTest
@testable import fearless

final class AssetListLayoutCoverageTests: XCTestCase {
    func testReplacingBannersRemovesThePreviousWalletBanner() {
        let view = ChainAssetListViewLayout()
        let old = UIView()
        let current = UIView()
        view.addBanners(view: old)
        view.addBanners(view: current)
        XCTAssertNil(old.superview)
        XCTAssertTrue(view.bannersView === current)
        XCTAssertEqual(view.headerViewContainer.arrangedSubviews.filter { $0 === current }.count, 1)
        XCTAssertTrue(current.isHidden)
    }

    func testReaddingTheSameBannerDoesNotDuplicateConstraints() {
        let view = ChainAssetListViewLayout()
        let banner = UIView()
        view.addBanners(view: banner)
        let initial = view.headerViewContainer.constraints.count
        view.addBanners(view: banner)
        XCTAssertEqual(view.headerViewContainer.arrangedSubviews.filter { $0 === banner }.count, 1)
        XCTAssertEqual(view.headerViewContainer.constraints.count, initial)
    }

    func testHeaderCanBeAddedRemovedAndRestored() throws {
        let view = ChainAssetListViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.layoutIfNeeded()
        view.setHeaderView()
        view.layoutIfNeeded()
        let header = try XCTUnwrap(view.tableView.tableHeaderView)
        XCTAssertTrue(view.headerViewContainer.isDescendant(of: header))
        XCTAssertEqual(header.bounds.width, 320)
        view.removeHeaderView()
        XCTAssertNil(view.tableView.tableHeaderView)
        view.setHeaderView()
        XCTAssertTrue(view.tableView.tableHeaderView === header)
    }

    func testFooterCanMoveBetweenEmptyAndPopulatedStates() {
        let view = ChainAssetListViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.layoutIfNeeded()
        view.setFooterView()
        XCTAssertNotNil(view.tableView.tableFooterView)
        view.removeFooterView()
        XCTAssertNil(view.footerButton.superview)
        let empty = view.viewForEmptyState(for: .allIsHidden)
        XCTAssertTrue(view.footerButton.isDescendant(of: empty))
        view.setFooterView()
        XCTAssertTrue(view.footerButton.isDescendant(of: view.tableView))
        XCTAssertFalse(view.footerButton.isDescendant(of: empty))
    }

    func testFooterHasStableActionHeightAfterRepeatedInstallation() {
        let view = ChainAssetListViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 640))
        view.layoutIfNeeded()
        view.setFooterView()
        let initialCount = view.tableView.tableFooterView?.subviews.count
        for _ in 0 ..< 3 {
            view.setFooterView()
            view.tableView.tableFooterView?.layoutIfNeeded()
            XCTAssertEqual(view.footerButton.frame.height, UIConstants.actionHeight, accuracy: 0.1)
            XCTAssertEqual(view.tableView.tableFooterView?.subviews.count, initialCount)
            XCTAssertTrue(view.footerButton.isDescendant(of: view.tableView))
        }
    }

    func testStateSpecificFooterTitlesRefreshAcrossAllStates() {
        let view = ChainAssetListViewLayout()
        view.locale = Locale(identifier: "en")
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let expected: [(AssetListState, String?)] = [
            (
                .defaultList(cells: [], withAnimate: false),
                R.string.localizable.walletManageAssets(preferredLanguages: ["en"])
            ),
            (.allIsHidden, R.string.localizable.walletManageAssets(preferredLanguages: ["en"])),
            (.chainHasNetworkIssue(chain: chain), R.string.localizable.tryAgain(preferredLanguages: ["en"])),
            (
                .chainHasAccountIssue(chain: chain),
                R.string.localizable.accountsAddAccount(preferredLanguages: ["en"])
            ),
            (.search(cells: []), nil)
        ]
        for (state, title) in expected {
            view.setFooterButtonTitle(for: state)
            XCTAssertEqual(view.footerButton.title(for: .normal), title)
        }
    }

    func testEmptyStateMessagesDistinguishHiddenSearchAndMissingAccount() throws {
        let view = ChainAssetListViewLayout()
        view.locale = Locale(identifier: "ja")
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let cases: [(AssetListState, String?)] = [
            (.defaultList(cells: [], withAnimate: false), nil),
            (.allIsHidden, R.string.localizable.walletAllAssetsHidden(preferredLanguages: ["ja"])),
            (
                .chainHasAccountIssue(chain: chain),
                R.string.localizable.accountNeededMessage(preferredLanguages: ["ja"])
            ),
            (.search(cells: []), R.string.localizable.emptyViewDescription(preferredLanguages: ["ja"]))
        ]
        for (state, text) in cases {
            let container = view.viewForEmptyState(for: state)
            let empty = try XCTUnwrap(descendants(container).compactMap { $0 as? EmptyView }.first)
            XCTAssertEqual(empty.text, text)
            XCTAssertEqual(empty.title, R.string.localizable.emptyViewTitle(preferredLanguages: ["ja"]))
        }
    }

    func testNetworkErrorHasAnActionableEmptyDescription() throws {
        let view = ChainAssetListViewLayout()
        let container = view
            .viewForEmptyState(for: .chainHasNetworkIssue(chain: ChainModelGenerator.generate(count: 1)[0]))
        let empty = try XCTUnwrap(descendants(container).compactMap { $0 as? EmptyView }.first)
        XCTAssertTrue(empty.text?.contains("Please try again") == true)
        XCTAssertNotNil(empty.image)
    }

    func testEmptyViewReconfigurationDoesNotAccumulateConstraints() {
        let view = EmptyView()
        let initial = constraintCount(view)
        for _ in 0 ..< 5 {
            view.iconMode = .smallFilled
            view.verticalOffset = 4
            view.contentAlignment = ContentAlignment(vertical: .top, horizontal: .center)
            view.iconMode = .bigFilledShadow
        }
        XCTAssertEqual(constraintCount(view), initial)
    }

    func testEmptyViewBindingReplacesBothTextValues() {
        let view = EmptyView()
        view.bind(viewModel: EmptyViewModel(title: "Old", description: "Old description"))
        view.bind(viewModel: EmptyViewModel(title: "New", description: "New description"))
        XCTAssertEqual(view.title, "New")
        XCTAssertEqual(view.text, "New description")
        view.title = nil
        view.text = nil
        XCTAssertNil(view.title)
        XCTAssertNil(view.text)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func constraintCount(_ view: UIView) -> Int {
        view.constraints.count + view.subviews.reduce(0) { $0 + constraintCount($1) }
    }
}
