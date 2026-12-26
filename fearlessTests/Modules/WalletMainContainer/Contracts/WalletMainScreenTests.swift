@testable import fearless
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class WalletMainScreenTests: XCTestCase {
    func testActualScreenAttachesBalanceAndInitialAssetPage() throws {
        let f = try WalletMainScreenFixture()
        XCTAssertTrue(f.balance.parent === f.screen)
        XCTAssertTrue(f.balance.view.superview === f.screen.rootView.walletBalanceViewContainer)
        XCTAssertTrue(f.screen.rootView.pageViewController.parent === f.screen)
        XCTAssertTrue(f.screen.rootView.pageViewController.viewControllers?.first === f.pages[0])
        XCTAssertTrue(f.output.loadedView === f.screen)
        XCTAssertEqual(f.output.loads, 1)
    }

    func testBalanceChildReceivesCompletedContainmentLifecycle() throws {
        let f = try WalletMainScreenFixture()
        XCTAssertEqual(f.balance.movedParents.count, 1)
        XCTAssertTrue(try XCTUnwrap(f.balance.movedParents.first) === f.screen)
    }

    func testActualHeaderButtonsDeliverExactlyTheirActions() throws {
        let f = try WalletMainScreenFixture()
        f.screen.rootView.switchWalletButton.sendActions(for: .touchUpInside)
        f.screen.rootView.scanQRButton.sendActions(for: .touchUpInside)
        f.screen.rootView.searchButton.sendActions(for: .touchUpInside)
        f.screen.rootView.selectNetworkButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["wallets", "qr", "search", "network"])
    }

    func testBalanceGestureIsInstalledOnTheActualBalanceContainer() throws {
        let f = try WalletMainScreenFixture()
        let gestures = try XCTUnwrap(f.screen.rootView.walletBalanceViewContainer.gestureRecognizers)
        XCTAssertEqual(gestures.count, 1)
        XCTAssertTrue(gestures[0] is UITapGestureRecognizer)
        XCTAssertTrue(gestures[0].view === f.screen.rootView.walletBalanceViewContainer)
    }

    func testModelBindsWalletAndNetworkAccessibilityValues() throws {
        let f = try WalletMainScreenFixture()
        f.screen.didReceiveViewModel(f.model(address: nil))
        XCTAssertEqual(f.screen.rootView.switchWalletButton.accessibilityValue, "Synthetic Wallet")
        XCTAssertEqual(f.screen.rootView.selectNetworkButton.accessibilityValue, "Synthetic Network")
        XCTAssertTrue(f.screen.rootView.addressCopyableLabel.isHidden)
        XCTAssertFalse(f.screen.rootView.switchWalletButton.accessibilityLabel?.isEmpty ?? true)
        XCTAssertFalse(f.screen.rootView.scanQRButton.accessibilityLabel?.isEmpty ?? true)
    }

    func testAddressVisibilityFollowsSuccessiveSelectedNetworkModels() throws {
        let f = try WalletMainScreenFixture()
        f.screen.didReceiveViewModel(f.model(address: "synthetic-visible-address"))
        XCTAssertFalse(f.screen.rootView.addressCopyableLabel.isHidden)
        XCTAssertEqual(f.screen.rootView.addressCopyableLabel.accessibilityValue, "synthetic-visible-address")
        f.screen.didReceiveViewModel(f.model(address: nil))
        XCTAssertTrue(f.screen.rootView.addressCopyableLabel.isHidden)
    }

    func testCopyCallbackUsesActualConfiguredLabelDelegate() throws {
        let f = try WalletMainScreenFixture()
        let callback = try XCTUnwrap(f.screen.rootView.addressCopyableLabel.onСopied)
        callback()
        XCTAssertEqual(f.output.events, ["copied"])
    }

    func testNftAvailabilityControlsNativeSegmentVisibility() throws {
        let f = try WalletMainScreenFixture()
        XCTAssertTrue(f.screen.rootView.segmentContainer.isHidden)
        f.screen.didReceiveNftAvailability(isNftAvailable: true)
        XCTAssertFalse(f.screen.rootView.segmentContainer.isHidden)
        f.screen.didReceiveNftAvailability(isNftAvailable: false)
        XCTAssertTrue(f.screen.rootView.segmentContainer.isHidden)
    }

    func testSelectingNftSegmentDisplaysTheActualNftPage() throws {
        let f = try WalletMainScreenFixture()
        f.screen.didSelect(1)
        XCTAssertTrue(f.screen.rootView.pageViewController.viewControllers?.first === f.pages[1])
    }

    func testSelectingAssetSegmentDisplaysTheActualAssetPage() throws {
        let f = try WalletMainScreenFixture()
        f.screen.didSelect(0)
        XCTAssertTrue(f.screen.rootView.pageViewController.viewControllers?.first === f.pages[0])
    }

    func testNativePageDirectionMatchesOrderedAssetAndNftSegments() {
        XCTAssertEqual(UIPageViewController.NavigationDirection(from: 0), .reverse)
        XCTAssertEqual(UIPageViewController.NavigationDirection(from: 1), .forward)
        XCTAssertNil(UIPageViewController.NavigationDirection(from: -1))
        XCTAssertNil(UIPageViewController.NavigationDirection(from: 2))
    }

    func testLocalizationRetainsNetworkModelAndExposesBothSegments() throws {
        let f = try WalletMainScreenFixture()
        f.screen.didReceiveViewModel(f.model(address: nil))
        f.screen.applyLocalization()
        XCTAssertEqual(f.screen.rootView.selectNetworkButton.accessibilityValue, "Synthetic Network")
        XCTAssertEqual(f.screen.rootView.locale.languageCode, "en")
        let segments = f.screen.rootView.segmentedControl
        segments.frame = CGRect(x: 0, y: 0, width: 358, height: 32)
        segments.setNeedsLayout()
        segments.layoutIfNeeded()
        let labels = WalletDetailsScreenFixture.descendants(segments, of: UILabel.self).compactMap(\.text)
        XCTAssertEqual(labels, [
            R.string.localizable.сurrenciesStubText(preferredLanguages: ["en"]),
            R.string.localizable.nftsStub(preferredLanguages: ["en"]),
        ])
    }

    func testNativeLayoutPlacesBalanceAndPagesWithinScreenBounds() throws {
        let balance = WalletMainChildController()
        let balanceView = BalanceInfoViewLayout()
        balanceView.bind(viewModel: BalanceInfoViewModel(
            dayChangeAttributedString: NSAttributedString(string: "+1 UNIT"), balanceString: "42 UNIT", infoButtonEnabled: false
        ))
        balance.view = balanceView
        let f = try WalletMainScreenFixture(balance: balance)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = f.screen
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.setNeedsLayout()
        window.layoutIfNeeded()
        f.screen.view.setNeedsLayout()
        f.screen.view.layoutIfNeeded()
        let root = f.screen.rootView
        XCTAssertGreaterThan(root.walletBalanceViewContainer.bounds.width, 0)
        XCTAssertGreaterThan(root.pageViewControllerContainer.bounds.height, 0)
        XCTAssertEqual(f.balance.view.bounds.size, root.walletBalanceViewContainer.bounds.size)
        let page = root.pageViewControllerContainer
        if page.isDescendant(of: root.headerScrollView) {
            let scroll = root.headerScrollView
            let rect = page.convert(page.bounds, to: scroll)
            XCTAssertLessThanOrEqual(rect.maxY, scroll.contentSize.height + 1)
            scroll.scrollRectToVisible(CGRect(x: rect.midX, y: rect.maxY - 1, width: 1, height: 1), animated: false)
            XCTAssertLessThanOrEqual(rect.maxY, scroll.bounds.maxY + 1)
        } else {
            XCTAssertLessThanOrEqual(page.frame.maxY, root.bounds.maxY + 1)
        }
    }
}

@MainActor
final class WalletMainScreenFixture {
    let output = WalletMainScreenOutput()
    let balance: WalletMainChildController
    let pages = [UIViewController(), UIViewController()]
    let screen: WalletMainContainerViewController
    init(balance: WalletMainChildController? = nil) throws {
        self.balance = balance ?? WalletMainChildController()
        screen = try WalletMainContainerViewController(balanceInfoViewController: self.balance, pageControllers: pages,
                                                       output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        screen.loadViewIfNeeded()
    }

    func model(address: String?) -> WalletMainContainerViewModel {
        WalletMainContainerViewModel(walletName: "Synthetic Wallet", selectedFilter: "Synthetic Network",
                                     selectedFilterImage: nil, address: address)
    }
}

final class WalletMainChildController: UIViewController {
    var movedParents: [UIViewController?] = []
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        movedParents.append(parent)
    }
}

final class WalletMainScreenOutput: WalletMainContainerViewOutput {
    weak var loadedView: WalletMainContainerViewInput?
    var loads = 0
    var events: [String] = []
    func didLoad(view: WalletMainContainerViewInput) {
        loadedView = view; loads += 1
    }

    func didTapOnSwitchWallet() {
        events.append("wallets")
    }

    func didTapOnQR() {
        events.append("qr")
    }

    func didTapSearch() {
        events.append("search")
    }

    func didTapSelectNetwork() {
        events.append("network")
    }

    func didTapOnBalance() {
        events.append("balance")
    }

    func addressDidCopied() {
        events.append("copied")
    }

    func didTapAccountScore() {
        events.append("score")
    }
}
