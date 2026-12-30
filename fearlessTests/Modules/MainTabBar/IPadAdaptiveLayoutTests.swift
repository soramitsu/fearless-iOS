import AVFoundation
import SoraFoundation
import SoraKeystore
import SoraUI
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

final class AdaptiveLayoutTests: XCTestCase {
    private let regularPad = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: .pad),
        UITraitCollection(horizontalSizeClass: .regular)
    ])
    private let compactPad = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: .pad),
        UITraitCollection(horizontalSizeClass: .compact)
    ])
    private let regularPhone = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: .phone),
        UITraitCollection(horizontalSizeClass: .regular)
    ])

    func testColumnInsetCentersTheColumnOnlyWhenTheContainerIsWider() {
        XCTAssertEqual(AdaptiveLayout.columnInset(containerWidth: 1194), 237)
        XCTAssertEqual(AdaptiveLayout.columnInset(containerWidth: 1195), 237)
        XCTAssertEqual(AdaptiveLayout.columnInset(containerWidth: 720), 0)
        XCTAssertEqual(AdaptiveLayout.columnInset(containerWidth: 375), 0)
        XCTAssertEqual(AdaptiveLayout.columnInset(containerWidth: 1366, maxWidth: 560), 403)
    }

    func testCustomContentUsesUIKitWindowAwareRegionOnIPad() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 375, height: 625))
        if #available(iOS 26.0, *) {
            view.traitOverrides.userInterfaceIdiom = .pad
            view.updateTraitsIfNeeded()
            XCTAssertTrue(AdaptiveLayout.contentLayoutGuide(in: view) ===
                view.layoutGuide(for: .safeArea(cornerAdaptation: .vertical)))
            XCTAssertEqual(
                AdaptiveLayout.contentInsets(in: view),
                view.edgeInsets(for: .safeArea(cornerAdaptation: .vertical))
            )
            view.traitOverrides.userInterfaceIdiom = .phone
            view.updateTraitsIfNeeded()
        }
        XCTAssertTrue(AdaptiveLayout.contentLayoutGuide(in: view) === view.safeAreaLayoutGuide)
        XCTAssertEqual(AdaptiveLayout.contentInsets(in: view), view.safeAreaInsets)
    }

    func testSheetCardKeepsItsMarginsInNarrowWindows() {
        XCTAssertEqual(AdaptiveLayout.sheetCardWidth(containerWidth: 1194), AdaptiveLayout.sheetWidth)
        XCTAssertEqual(AdaptiveLayout.sheetCardWidth(containerWidth: 500), 452)
        XCTAssertEqual(AdaptiveLayout.sheetCardWidth(containerWidth: 10), 0)
    }

    func testRegularWidthMeansAnIPadWithRegularHorizontalSizeClass() {
        XCTAssertTrue(AdaptiveLayout.isRegularWidth(regularPad))
        XCTAssertFalse(AdaptiveLayout.isRegularWidth(compactPad))
        XCTAssertFalse(AdaptiveLayout.isRegularWidth(regularPhone))
    }

    func testContentColumnFollowsTheSizeClassAndKeepsVerticalInsets() {
        let screen = UIViewController()
        screen.additionalSafeAreaInsets.bottom = 30

        screen.applyAdaptiveContentColumn(containerWidth: 1194, containerSafeArea: .zero, traits: regularPad)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 237)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 237)
        XCTAssertEqual(screen.additionalSafeAreaInsets.bottom, 30)

        let sidebarSafeArea = UIEdgeInsets(top: 0, left: 100, bottom: 0, right: 0)
        screen.applyAdaptiveContentColumn(containerWidth: 1194, containerSafeArea: sidebarSafeArea, traits: regularPad)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 187)

        screen.applyAdaptiveContentColumn(containerWidth: 1194, containerSafeArea: .zero, traits: compactPad)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 0)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 0)
        XCTAssertEqual(screen.additionalSafeAreaInsets.bottom, 30)
    }

    func testFullScreenPresentationOutsideNavigationCentersItsOwnColumn() {
        guard #available(iOS 17.0, *) else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        XCTAssertNotNil(scene, "Window traits need a live window scene")
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: 1194, height: 834)
        window.traitOverrides.userInterfaceIdiom = .pad
        window.traitOverrides.horizontalSizeClass = .regular
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.updateTraitsIfNeeded()
        controller.view.frame = window.bounds
        controller.applyAdaptiveContentColumnOutsideNavigation()
        let usableWidth = window.bounds.inset(by: window.safeAreaInsets).width
        let expectedInset = floor((usableWidth - 720) / 2)
        XCTAssertEqual(controller.additionalSafeAreaInsets.left, expectedInset)
        XCTAssertEqual(controller.additionalSafeAreaInsets.right, expectedInset)

        let stacked = UIViewController()
        let navigation = UINavigationController(rootViewController: stacked)
        stacked.applyAdaptiveContentColumnOutsideNavigation()
        XCTAssertEqual(stacked.additionalSafeAreaInsets, .zero)
        XCTAssertNotNil(navigation.topViewController)
    }

    func testFullWidthScreensKeepTheWholeContainer() {
        let screen = FullWidthScreen()

        screen.applyAdaptiveContentColumn(containerWidth: 1366, containerSafeArea: .zero, traits: regularPad)

        XCTAssertEqual(screen.additionalSafeAreaInsets, .zero)
    }

    func testShareSheetIsAnchoredInsideThePresentingScreen() {
        let host = UIViewController()
        host.view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let share = UIActivityViewController(activityItems: ["fearless"], applicationActivities: nil)

        host.anchorPopover(of: share)

        guard let popover = share.popoverPresentationController else {
            assertOnlyAnIPhoneHasNoPopover()
            return
        }
        XCTAssertTrue(popover.sourceView === host.view)
        XCTAssertEqual(popover.sourceRect, CGRect(x: 400, y: 300, width: 0, height: 0))
        XCTAssertEqual(popover.permittedArrowDirections, [])
    }

    func testExistingSourceViewAnchorIsKept() {
        let host = UIViewController()
        host.loadViewIfNeeded()
        let anchor = UIView(frame: CGRect(x: 10, y: 10, width: 44, height: 44))
        host.view.addSubview(anchor)
        let share = UIActivityViewController(activityItems: ["fearless"], applicationActivities: nil)
        guard let popover = share.popoverPresentationController else {
            assertOnlyAnIPhoneHasNoPopover()
            return
        }
        popover.sourceView = anchor
        popover.sourceRect = anchor.bounds

        host.anchorPopover(of: share)

        XCTAssertTrue(popover.sourceView === anchor)
        XCTAssertEqual(popover.sourceRect, anchor.bounds)
    }

    /// An iPhone before iOS 26 gives a share sheet no popover, so there is nothing to
    /// anchor. An iPad must have one: presenting it unanchored raises an exception.
    private func assertOnlyAnIPhoneHasNoPopover() {
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom, .phone)
    }

    func testNonPopoverPresentationsAreLeftAlone() {
        let host = UIViewController()
        host.loadViewIfNeeded()
        let sheet = UIViewController()
        sheet.modalPresentationStyle = .formSheet

        host.anchorPopover(of: sheet)

        XCTAssertNil(sheet.popoverPresentationController)
    }
}

final class ScanQRCameraOrientationTests: XCTestCase {
    func testCameraPreviewFollowsEveryInterfaceOrientation() {
        XCTAssertEqual(ScanQRViewController.videoRotationAngle(for: .portrait), 90)
        XCTAssertEqual(ScanQRViewController.videoRotationAngle(for: .landscapeRight), 0)
        XCTAssertEqual(ScanQRViewController.videoRotationAngle(for: .landscapeLeft), 180)
        XCTAssertEqual(ScanQRViewController.videoRotationAngle(for: .portraitUpsideDown), 270)
        XCTAssertEqual(ScanQRViewController.videoRotationAngle(for: .unknown), 90)
    }

    func testPreIOS17PreviewOrientationMatchesTheInterface() {
        XCTAssertEqual(ScanQRViewController.videoOrientation(for: .portrait), .portrait)
        XCTAssertEqual(ScanQRViewController.videoOrientation(for: .landscapeRight), .landscapeRight)
        XCTAssertEqual(ScanQRViewController.videoOrientation(for: .landscapeLeft), .landscapeLeft)
        XCTAssertEqual(ScanQRViewController.videoOrientation(for: .portraitUpsideDown), .portraitUpsideDown)
    }
}

final class MainTabBarAdaptiveTabsTests: XCTestCase {
    func testIPadUsesSidebarTabsForEveryDestination() throws {
        guard #available(iOS 18.0, *) else {
            throw XCTSkip("Sidebar tabs need iOS 18")
        }
        let (tabBar, controllers) = makeTabBar(idiom: .pad)

        XCTAssertTrue(tabBar.usesAdaptiveTabs)
        XCTAssertEqual(tabBar.mode, .tabSidebar)
        XCTAssertEqual(tabBar.tabs.map(\.identifier), MainTabBarDestination.allCases.map(\.tabIdentifier))
        XCTAssertEqual(tabBar.tabs.map(\.title), MainTabBarDestination.allCases.map(\.title))
        for destination in MainTabBarDestination.allCases {
            XCTAssertTrue(tabBar.controller(for: destination) === controllers[destination.rawValue])
        }
    }

    func testIPadSelectionAndReselectionWorkByDestination() throws {
        guard #available(iOS 18.0, *) else {
            throw XCTSkip("Sidebar tabs need iOS 18")
        }
        let (tabBar, controllers) = makeTabBar(idiom: .pad)
        tabBar.loadViewIfNeeded()

        tabBar.select(destination: .settings)
        XCTAssertEqual(tabBar.selectedDestination, .settings)

        let swapNavigation = try XCTUnwrap(controllers[MainTabBarDestination.polkaswap.rawValue] as? UINavigationController)
        tabBar.select(destination: .polkaswap)
        swapNavigation.pushViewController(UIViewController(), animated: false)
        tabBar.select(destination: .polkaswap)

        XCTAssertEqual(tabBar.selectedDestination, .polkaswap)
        XCTAssertEqual(swapNavigation.viewControllers.count, 1)
    }

    func testIPadReplacesOneDestinationAndKeepsTheSelection() throws {
        guard #available(iOS 18.0, *) else {
            throw XCTSkip("Sidebar tabs need iOS 18")
        }
        let (tabBar, _) = makeTabBar(idiom: .pad)
        tabBar.loadViewIfNeeded()
        tabBar.select(destination: .crossChain)
        let untouchedTab = tabBar.tab(forIdentifier: MainTabBarDestination.settings.tabIdentifier)

        let replacement = UINavigationController(rootViewController: UIViewController())
        tabBar.didReplaceView(for: replacement, for: MainTabBarDestination.portfolio.rawValue)

        XCTAssertTrue(tabBar.controller(for: .portfolio) === replacement)
        XCTAssertEqual(tabBar.tabs.count, MainTabBarDestination.allCases.count)
        XCTAssertTrue(tabBar.tab(forIdentifier: MainTabBarDestination.settings.tabIdentifier) === untouchedTab)
        XCTAssertEqual(tabBar.selectedDestination, .crossChain)
    }

    func testIPhoneKeepsTheCustomTabBar() {
        let (tabBar, controllers) = makeTabBar(idiom: .phone)
        tabBar.loadViewIfNeeded()

        XCTAssertFalse(tabBar.usesAdaptiveTabs)
        XCTAssertEqual(tabBar.viewControllers?.count, controllers.count)

        tabBar.select(destination: .crossChain)

        XCTAssertEqual(tabBar.selectedIndex, MainTabBarDestination.crossChain.rawValue)
        XCTAssertEqual(tabBar.selectedDestination, .crossChain)
    }

    func testDestinationsRoundTripThroughTabIdentifiers() {
        for destination in MainTabBarDestination.allCases {
            XCTAssertEqual(MainTabBarDestination(tabIdentifier: destination.tabIdentifier), destination)
        }
        XCTAssertNil(MainTabBarDestination(tabIdentifier: "fearless.tab.unknown"))
    }

    private func makeTabBar(idiom: UIUserInterfaceIdiom) -> (MainTabBarViewController, [UIViewController]) {
        let controllers = MainTabBarDestination.allCases.map { _ in
            UINavigationController(rootViewController: UIViewController()) as UIViewController
        }
        let tabBar = MainTabBarViewController(
            viewControllers: controllers,
            presenter: AdaptiveTabsPresenterStub(),
            localizationManager: LocalizationManager.shared,
            idiom: idiom
        )
        return (tabBar, controllers)
    }
}

private final class FullWidthScreen: UIViewController, AdaptiveFullWidthContent {}

private final class AdaptiveTabsPresenterStub: MainTabBarPresenterProtocol {
    func didLoad(view _: MainTabBarViewProtocol) {}
}

final class IPadPickerPresentationTests: XCTestCase {
    func testPickerFactoryKeepsTheExistingIPhonePresentation() {
        XCTAssertTrue(ModalSheetBlurPresentationFactory.forPicker(configuration: .fearless, idiom: .phone)
            is ModalSheetPresentationFactory)
        XCTAssertTrue(ModalSheetBlurPresentationFactory.forPicker(configuration: .fearless, idiom: .pad)
            is ModalSheetBlurPresentationFactory)
    }

    func testPickerCardFollowsRotationAndReturnsToBottomSheetInCompactWidth() {
        let picker = UIViewController()
        picker.preferredContentSize = CGSize(width: 0, height: 300)
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: picker, presenting: UIViewController(),
            configuration: .fearless, usesPreferredContentSize: true
        )
        let container = PickerLayoutContainer(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame.width, 560)
        XCTAssertEqual(picker.view.frame.height, 300)
        XCTAssertEqual(picker.view.center.x, 417)
        XCTAssertEqual(picker.view.center.y, 599)
        XCTAssertEqual(picker.view.layer.cornerRadius, AdaptiveLayout.sheetCornerRadius)

        container.frame = CGRect(x: 0, y: 0, width: 1194, height: 834)
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.center.x, 597)
        XCTAssertEqual(picker.view.center.y, 419)
        XCTAssertEqual(picker.view.frame.height, 300)

        container.frame = CGRect(x: 0, y: 0, width: 375, height: 834)
        container.horizontalSizeClass = .compact
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame, CGRect(x: 0, y: 514, width: 375, height: 320))
        XCTAssertEqual(picker.view.layer.cornerRadius, 0)

        container.frame = CGRect(x: 0, y: 0, width: 834, height: 1194)
        container.horizontalSizeClass = .regular
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame.width, 560)
        XCTAssertEqual(picker.view.center.x, 417)
    }

    func testLongPickerKeepsItsHeaderAndScrollableTableInsideTheSafeArea() {
        let picker = UIViewController()
        picker.preferredContentSize = CGSize(width: 0, height: 3000)
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: picker, presenting: UIViewController(),
            configuration: .fearless, usesPreferredContentSize: true
        )
        let container = PickerLayoutContainer(frame: CGRect(x: 0, y: 0, width: 500, height: 700))
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame, CGRect(x: 24, y: 48, width: 452, height: 608))

        picker.preferredContentSize.height = 140
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame.height, 140)
        XCTAssertEqual(picker.view.center.y, 352)
    }

    func testPickerSelectionDismissesThroughAppPresentationAndCallsBackOnce() throws {
        let picker = PickerDismissalSpy()
        picker.viewModels = ["First", "Second", "Third"].map { title in
            LocalizableResource { _ in TitleWithSubtitleViewModel(title: title) }
        }
        var selections: [Int] = []
        picker.selectionCallback = { selections.append($0) }
        let factory = ModalSheetBlurPresentationFactory(configuration: .fearless, usesPreferredContentSize: true)
        let host = UIViewController()
        let presentation = try XCTUnwrap(factory.presentationController(
            forPresented: picker, presenting: host, source: host
        ) as? ModalSheetBlurPresentationController)
        XCTAssertTrue(picker.presenter === presentation)

        picker.tableView(UITableView(), didSelectRowAt: IndexPath(row: 2, section: 0))

        XCTAssertEqual(picker.dismissCount, 1)
        XCTAssertEqual(selections, [2])
        XCTAssertEqual(picker.selectedIndex, 2)
    }

    func testInteractiveDismissalTracksTheActiveTransition() throws {
        let factory = ModalSheetBlurPresentationFactory(configuration: .fearless, usesPreferredContentSize: true)
        let host = UIViewController()
        let picker = UIViewController()
        let presentation = try XCTUnwrap(factory.presentationController(
            forPresented: picker, presenting: host, source: host
        ) as? ModalSheetBlurPresentationController)
        let animator = try XCTUnwrap(factory.animationController(forDismissed: picker))
        XCTAssertNil(factory.interactionControllerForDismissal(using: animator))
        let interaction = UIPercentDrivenInteractiveTransition()
        presentation.interactiveDismissal = interaction
        XCTAssertTrue(factory.interactionControllerForDismissal(using: animator) === interaction)
        presentation.interactiveDismissal = nil
        XCTAssertNil(factory.interactionControllerForDismissal(using: animator))
    }

    func testOtherSheetsKeepTheirExistingPullToDismiss() throws {
        let factory = ModalSheetBlurPresentationFactory(configuration: .fearless)
        let host = UIViewController()
        let sheet = UIViewController()
        let presentation = try XCTUnwrap(factory.presentationController(
            forPresented: sheet, presenting: host, source: host
        ) as? ModalSheetBlurPresentationController)
        let animator = try XCTUnwrap(factory.animationController(forDismissed: sheet))
        presentation.interactiveDismissal = UIPercentDrivenInteractiveTransition()
        XCTAssertNil(factory.interactionControllerForDismissal(using: animator))
    }
}

private final class PickerLayoutContainer: UIView {
    var horizontalSizeClass: UIUserInterfaceSizeClass = .regular
    override var traitCollection: UITraitCollection {
        UITraitCollection(traitsFrom: [
            super.traitCollection,
            UITraitCollection(userInterfaceIdiom: .pad),
            UITraitCollection(horizontalSizeClass: horizontalSizeClass)
        ])
    }

    override var safeAreaInsets: UIEdgeInsets {
        UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)
    }
}

private final class PickerDismissalSpy: ModalPickerViewController<
    TitleWithSubtitleTableViewCell, TitleWithSubtitleViewModel
> {
    var dismissCount = 0
    override func dismiss(animated _: Bool, completion: (() -> Void)? = nil) {
        dismissCount += 1
        completion?()
    }
}

final class IPadWorkspaceLayoutTests: XCTestCase {
    func testColumnsRequireUsableWidthAndRespectAccessibleText() {
        let traits = padTraits()
        XCTAssertFalse(AdaptiveLayout.showsColumns(in: 819, traits: traits))
        XCTAssertTrue(AdaptiveLayout.showsColumns(in: 834, traits: traits))
        XCTAssertFalse(AdaptiveLayout.showsColumns(in: 1194, traits: padTraits(category: .accessibilityExtraLarge)))
        XCTAssertFalse(AdaptiveLayout.showsColumns(in: 1194, traits: UITraitCollection(userInterfaceIdiom: .phone)))
    }

    func testSettingsColumnsPreserveDestinationsAndSwitchToOneListOnResize() {
        let presenter = IPadProfilePresenterSpy()
        let controller = ProfileViewController(
            presenter: presenter,
            iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        let host = host(controller, width: 1194, height: 834)
        controller.didReceive(state: .loaded(IPadProfileFixture.model()))
        controller.rootView.layoutIfNeeded()
        let primary = controller.rootView.tableView
        let secondary = controller.rootView.secondaryTableView
        XCTAssertTrue(controller.rootView.usesColumns)
        XCTAssertFalse(secondary.isHidden)
        XCTAssertLessThan(primary.frame.maxX, secondary.frame.minX)
        XCTAssertEqual(controller.numberOfSections(in: primary), 4)
        // Connections, preferences, advanced, about and logout.
        XCTAssertEqual(controller.numberOfSections(in: secondary), 5)
        controller.tableView(primary, didSelectRowAt: IndexPath(row: 0, section: 1))
        controller.tableView(secondary, didSelectRowAt: IndexPath(row: 0, section: 1))
        XCTAssertEqual(presenter.options, [.accountList, .currency])
        controller.tableView(primary, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(presenter.accountDetailsCalls, 1)

        resize(controller, in: host, width: 600, height: 834)
        XCTAssertFalse(controller.rootView.usesColumns)
        XCTAssertTrue(secondary.isHidden)
        XCTAssertEqual(controller.numberOfSections(in: primary), 9)
        XCTAssertEqual(controller.numberOfSections(in: secondary), 0)
        controller.tableView(primary, didSelectRowAt: IndexPath(row: 0, section: 5))
        XCTAssertEqual(presenter.options, [.accountList, .currency, .currency])
        resize(controller, in: host, width: 1194, height: 834)
        XCTAssertEqual(controller.numberOfSections(in: primary), 4)
        XCTAssertEqual(controller.numberOfSections(in: secondary), 5)
        // The advanced section keeps its rows in the second column.
        controller.tableView(secondary, didSelectRowAt: IndexPath(row: 0, section: 2))
        XCTAssertEqual(presenter.options.last, .previousData)
    }

    func testIPhoneSettingsKeepOneFullScreenList() {
        let controller = ProfileViewController(
            presenter: IPadProfilePresenterSpy(), iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        let phone = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceIdiom: .phone), UITraitCollection(horizontalSizeClass: .compact)
        ])
        _ = host(controller, width: 402, height: 874, traits: phone)
        controller.rootView.layoutIfNeeded()
        XCTAssertFalse(controller.rootView.usesColumns)
        XCTAssertTrue(controller.rootView.secondaryTableView.isHidden)
        XCTAssertEqual(controller.rootView.tableView.frame, controller.rootView.bounds)
        XCTAssertEqual(controller.rootView.tableView.contentInsetAdjustmentBehavior, .automatic)
    }

    func testSettingsUseOneReadableColumnForAccessibleText() {
        let controller = ProfileViewController(
            presenter: IPadProfilePresenterSpy(), iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        let host = host(controller, width: 1194, height: 834, traits: padTraits(category: .accessibilityExtraLarge))
        controller.rootView.layoutIfNeeded()
        XCTAssertFalse(controller.rootView.usesColumns)
        XCTAssertEqual(controller.rootView.tableView.frame.width, 720)
        XCTAssertNotNil(host.children.first)
    }

    func testSettingsReflowWhenSidebarChangesSafeAreaWithoutResizing() {
        let controller = ProfileViewController(
            presenter: IPadProfilePresenterSpy(), iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        let parent = host(controller, width: 1194, height: 834)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        XCTAssertNotNil(scene, "Safe-area propagation needs a live window scene")
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        let frame = CGRect(x: 0, y: 0, width: 1194, height: 834)
        window.frame = frame
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.frame = frame
        parent.view.frame = frame
        controller.view.frame = frame
        parent.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        let layout = controller.rootView
        let originalBounds = layout.bounds
        let originalSafeInsets = layout.safeAreaInsets
        let columnWidth = (originalBounds.inset(by: originalSafeInsets).width - 72) / 2
        XCTAssertEqual(layout.tableView.frame.minX, originalSafeInsets.left + 24)
        XCTAssertEqual(layout.tableView.frame.width, columnWidth)

        controller.additionalSafeAreaInsets.left = 280
        layout.safeAreaInsetsDidChange()
        layout.layoutIfNeeded()
        XCTAssertEqual(layout.bounds, originalBounds)
        XCTAssertEqual(layout.safeAreaInsets.left, originalSafeInsets.left + 280)
        XCTAssertEqual(layout.tableView.frame.minX, originalSafeInsets.left + 304)
        XCTAssertEqual(layout.tableView.frame.width, columnWidth - 140)
        XCTAssertEqual(layout.secondaryTableView.frame.minX, originalSafeInsets.left + 280 + 48 + columnWidth - 140)
        XCTAssertEqual(layout.secondaryTableView.frame.width, columnWidth - 140)

        controller.additionalSafeAreaInsets.left = 0
        layout.safeAreaInsetsDidChange()
        layout.layoutIfNeeded()
        XCTAssertEqual(layout.bounds, originalBounds)
        XCTAssertEqual(layout.safeAreaInsets.left, originalSafeInsets.left)
        XCTAssertEqual(layout.tableView.frame.minX, originalSafeInsets.left + 24)
        XCTAssertEqual(layout.tableView.frame.width, columnWidth)
    }

    func testWalletSplitsByTheWidthLeftBesideTheSidebar() {
        let controller = UIViewController()
        let layout = WalletMainContainerViewLayout(frame: .zero)
        controller.view = layout
        let parent = host(controller, width: 1194, height: 834)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        XCTAssertNotNil(scene, "Safe-area propagation needs a live window scene")
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: 1194, height: 834)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func layOut(width: CGFloat, sidebar: CGFloat) {
            window.frame.size.width = width + window.safeAreaInsets.left + window.safeAreaInsets.right
            parent.view.frame = window.bounds
            controller.view.frame = parent.view.bounds
            controller.additionalSafeAreaInsets.left = sidebar
            layout.safeAreaInsetsDidChange()
            parent.view.layoutIfNeeded()
            layout.layoutIfNeeded()
        }
        let header = layout.headerScrollView
        let list = layout.pageViewControllerContainer

        layOut(width: 1194, sidebar: 280)
        XCTAssertGreaterThanOrEqual(list.frame.minX, header.frame.maxX)

        layOut(width: 900, sidebar: 280)
        // In the column the list scrolls with the header as one page, under the whole header.
        let content = layout.contentView
        XCTAssertGreaterThanOrEqual(
            list.convert(list.bounds, to: layout).minY,
            content.convert(content.bounds, to: layout).maxY
        )
        XCTAssertEqual(list.frame.width, header.frame.width)

        layOut(width: 900, sidebar: 0)
        XCTAssertGreaterThanOrEqual(list.frame.minX, header.frame.maxX)
    }

    func testAssetSummaryAndHistoryUseWindowDimensionsAcrossRotationAndResize() {
        let controller = IPadContainerSpy()
        let summary = IPadSummarySpy()
        let detail = IPadDetailSpy()
        controller.content = summary
        controller.draggable = detail
        let host = host(controller, width: 1194, height: 834)
        controller.layoutAdaptivePanels()
        XCTAssertTrue(controller.usesAdaptiveColumns)
        XCTAssertEqual(controller.scrollView.frame.width, 320)
        XCTAssertTrue(detail.view.superview === controller.view)
        XCTAssertGreaterThan(detail.view.frame.width, 600)
        XCTAssertGreaterThan(detail.view.frame.minX, controller.scrollView.frame.maxX)
        XCTAssertTrue(detail.embedded)
        XCTAssertEqual(detail.state, .full)
        XCTAssertTrue(summary.parent === controller)
        XCTAssertTrue(detail.parent === controller)

        resize(controller, in: host, width: 834, height: 1194)
        controller.layoutAdaptivePanels()
        XCTAssertTrue(controller.usesAdaptiveColumns)
        XCTAssertEqual(detail.view.frame.width, 442)
        XCTAssertEqual(detail.view.frame.maxX, 810)
        resize(controller, in: host, width: 500, height: 500)
        controller.layoutAdaptivePanels()
        XCTAssertFalse(controller.usesAdaptiveColumns)
        XCTAssertTrue(detail.view.superview === controller.scrollView)
        XCTAssertEqual(summary.view.frame.width, 500)
        XCTAssertEqual(detail.view.frame.width, 500)
        XCTAssertGreaterThan(detail.view.frame.minY, summary.preferredContentHeight)
        XCTAssertFalse(detail.embedded)
        XCTAssertEqual(detail.state, .compact)
        resize(controller, in: host, width: 375, height: 320, traits: padTraits(sizeClass: .compact))
        controller.layoutAdaptivePanels()
        XCTAssertEqual(detail.view.frame.width, 375)
        XCTAssertGreaterThan(controller.scrollView.contentSize.height, controller.scrollView.bounds.height)
        controller.wantsTransit(to: .full, animating: false)
        XCTAssertEqual(detail.view.frame, CGRect(origin: .zero, size: controller.scrollView.bounds.size))
        controller.wantsTransit(to: .compact, animating: false)
        XCTAssertGreaterThanOrEqual(detail.view.frame.height, 160)
        resize(controller, in: host, width: 1194, height: 834)
        controller.layoutAdaptivePanels()
        XCTAssertTrue(controller.content === summary)
        XCTAssertTrue(controller.draggable === detail)
        XCTAssertEqual(controller.children.count, 2)
    }

    func testIntrinsicSheetReflowsBetweenCardAndBottomSheetWithoutDuplicateConstraints() {
        let container = IPadResizableContainer(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
        let card = UIView()
        card.layer.cornerRadius = 20
        container.addSubview(card)
        card.heightAnchor.constraint(equalToConstant: 260).isActive = true
        let layout = AdaptiveSheetLayout()
        layout.apply(to: card, in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(card.frame.width, 560)
        XCTAssertEqual(card.center.x, 417)
        XCTAssertEqual(card.center.y, 597)
        let regularConstraintCount = container.constraints.count
        container.bounds.size = CGSize(width: 500, height: 600)
        layout.apply(to: card, in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(card.frame.width, 452)
        container.sizeClass = .compact
        container.bounds.size = CGSize(width: 375, height: 600)
        layout.apply(to: card, in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 340, width: 375, height: 260))
        XCTAssertEqual(card.layer.cornerRadius, 20)
        container.sizeClass = .regular
        container.bounds.size = CGSize(width: 1194, height: 834)
        layout.apply(to: card, in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(card.frame.width, 560)
        XCTAssertEqual(card.center.x, 597)
        XCTAssertEqual(container.constraints.count, regularConstraintCount)
    }

    func testHistorySidePanelRemovesSheetAffordancesAndAllowsScrolling() {
        let layout = WalletTransactionHistoryViewLayout()
        layout.setEmbeddedInColumns(true)
        XCTAssertTrue(layout.closeButton.isHidden)
        XCTAssertTrue(layout.panIndicatorView.isHidden)
        XCTAssertTrue(layout.tableView.isScrollEnabled)
        XCTAssertTrue(layout.tableView.showsVerticalScrollIndicator)
        layout.setEmbeddedInColumns(false)
        XCTAssertFalse(layout.panIndicatorView.isHidden)
    }

    private func padTraits(
        sizeClass: UIUserInterfaceSizeClass = .regular,
        category: UIContentSizeCategory = .large
    ) -> UITraitCollection {
        UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceIdiom: .pad), UITraitCollection(horizontalSizeClass: sizeClass),
            UITraitCollection(preferredContentSizeCategory: category)
        ])
    }

    private func host(
        _ child: UIViewController, width: CGFloat, height: CGFloat, traits: UITraitCollection? = nil
    ) -> UIViewController {
        let host = UIViewController()
        host.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.addChild(child)
        host.setOverrideTraitCollection(traits ?? padTraits(), forChild: child)
        child.view.frame = host.view.bounds
        host.view.addSubview(child.view)
        child.didMove(toParent: host)
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
        return host
    }

    private func resize(
        _ child: UIViewController, in host: UIViewController, width: CGFloat, height: CGFloat,
        traits: UITraitCollection? = nil
    ) {
        host.view.frame.size = CGSize(width: width, height: height)
        host.setOverrideTraitCollection(traits ?? padTraits(), forChild: child)
        child.view.frame = host.view.bounds
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
    }
}

private final class IPadProfilePresenterSpy: ProfilePresenterProtocol {
    var options: [ProfileOption] = []
    var accountDetailsCalls = 0
    func didLoad(view _: ProfileViewProtocol) {}
    func activateAccountDetails() {
        accountDetailsCalls += 1
    }

    func activateOption(_ option: ProfileOption) {
        options.append(option)
    }

    func logout() {}
    func switcherValueChanged(isOn _: Bool, index _: Int) {}
}

private enum IPadProfileFixture {
    static func model() -> ProfileViewModelProtocol {
        ProfileViewModelFactory(
            iconGenerator: UniversalIconGenerator(),
            biometry: IPadBiometryStub(),
            settings: InMemorySettingsManager()
        ).createProfileViewModel(
            from: AccountGenerator.generateMetaAccount(),
            locale: Locale(identifier: "en"),
            language: Language(code: "en"),
            currency: Currency.defaultCurrency(),
            balance: nil,
            missingAccountIssue: []
        )
    }
}

private struct IPadBiometryStub: BiometryAuthProtocol {
    var availableBiometryType: AvailableBiometryType { .none }

    func authenticate(
        localizedReason _: String,
        completionQueue: DispatchQueue,
        completionBlock: @escaping (Bool) -> Void
    ) {
        completionQueue.async {
            completionBlock(false)
        }
    }
}

private final class IPadContainerSpy: ContainerViewController {
    override var supportsAdaptiveColumns: Bool {
        true
    }
}

private final class IPadSummarySpy: UIViewController, Containable {
    var contentView: UIView {
        view
    }

    var contentInsets: UIEdgeInsets = .zero
    var preferredContentHeight: CGFloat = 300
    var observable = ViewModelObserverContainer<ContainableObserver>()
    func setContentInsets(_ contentInsets: UIEdgeInsets, animated _: Bool) {
        self.contentInsets = contentInsets
    }
}

private final class IPadDetailSpy: UIViewController, Draggable, AdaptiveSidePanel {
    var draggableView: UIView {
        view
    }

    weak var delegate: DraggableDelegate?
    var scrollPanRecognizer: UIPanGestureRecognizer? {
        nil
    }

    var state: DraggableState = .compact
    var embedded = false
    func set(dragableState: DraggableState, animated _: Bool) {
        state = dragableState
    }

    func set(contentInsets _: UIEdgeInsets, for _: DraggableState) {}
    func canDrag(from _: DraggableState) -> Bool {
        true
    }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame: CGRect) {
        view.frame = finalFrame
    }

    func setEmbeddedInColumns(_ embedded: Bool) {
        self.embedded = embedded
    }
}

private final class IPadResizableContainer: UIView {
    var sizeClass: UIUserInterfaceSizeClass = .regular
    override var traitCollection: UITraitCollection {
        UITraitCollection(traitsFrom: [
            super.traitCollection,
            UITraitCollection(userInterfaceIdiom: .pad), UITraitCollection(horizontalSizeClass: sizeClass)
        ])
    }
}

final class IPadSheetAlertLayoutTests: XCTestCase {
    func testLongMessageScrollsThenReturnsInlineWhenWindowExpands() throws {
        guard #available(iOS 17.0, *) else { return }
        let message = String(repeating: "Long warning. ", count: 35)
        let action = SheetAlertPresentableAction(title: "Continue")
        let view = SheetAlertViewLayout(viewModel: SheetAlertPresentableViewModel(
            title: "Title", message: message, actions: [action], closeAction: "Dismiss"
        ))
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 560, height: 420))
        container.addSubview(view)
        view.traitOverrides.userInterfaceIdiom = .pad
        view.updateTraitsIfNeeded()
        view.frame = container.bounds
        view.layoutIfNeeded()
        let label = try XCTUnwrap(descendants(view).compactMap { $0 as? UILabel }.first { $0.text == message })
        let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? ScrollableContainerView }.first)
        XCTAssertTrue(label.isDescendant(of: scroll))
        XCTAssertFalse(scroll.isHidden)
        let compactHeight = scroll.constraints.first { $0.firstAttribute == .height && $0.isActive }
        XCTAssertNotNil(compactHeight)
        XCTAssertGreaterThanOrEqual(action.button.frame.height, 44)

        container.frame.size.height = 1400
        view.frame = container.bounds
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertFalse(label.isDescendant(of: scroll))
        XCTAssertTrue(scroll.isHidden)
        XCTAssertFalse(compactHeight?.isActive ?? true)

        container.frame.size.height = 420
        view.frame = container.bounds
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertTrue(label.isDescendant(of: scroll))
        XCTAssertFalse(scroll.isHidden)
        XCTAssertEqual(scroll.constraints.filter { $0.firstAttribute == .height && $0.isActive }.count, 1)
    }

    func testScrollingSheetFillsTheSafeAreaAsBottomSheetAndCard() {
        let container = IPadResizableContainer(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
        let sheet = UIView()
        sheet.layer.cornerRadius = 20
        sheet.layer.cornerCurve = .circular
        container.addSubview(sheet)
        let layout = AdaptiveSheetLayout()
        layout.apply(to: sheet, in: container, fillsHeight: true)
        container.layoutIfNeeded()
        XCTAssertEqual(sheet.frame, cardFrame(width: 560, filling: container))
        XCTAssertEqual(sheet.layer.cornerRadius, AdaptiveLayout.sheetCornerRadius)
        XCTAssertEqual(sheet.layer.cornerCurve, .continuous)

        container.sizeClass = .compact
        container.bounds.size = CGSize(width: 375, height: 600)
        layout.apply(to: sheet, in: container, fillsHeight: true)
        container.layoutIfNeeded()
        XCTAssertEqual(sheet.frame, CGRect(x: 0, y: 0, width: 375, height: 600))
        XCTAssertEqual(sheet.layer.cornerRadius, 20)
        XCTAssertEqual(sheet.layer.cornerCurve, .circular)
    }

    func testOwnBottomPanelsBecomeCardsOnlyInRegularWidth() {
        let container = IPadResizableContainer(frame: CGRect(x: 0, y: 0, width: 1194, height: 834))
        let panel = UIView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(panel)
        panel.heightAnchor.constraint(equalToConstant: 300).isActive = true
        let placement = AdaptivePanelPlacement(panel: panel, in: container, compact: [
            panel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        placement.update(for: container.traitCollection)
        container.layoutIfNeeded()
        XCTAssertEqual(panel.frame, CGRect(x: 317, y: 267, width: 560, height: 300))

        container.sizeClass = .compact
        container.bounds.size = CGSize(width: 375, height: 667)
        placement.update(for: container.traitCollection)
        container.layoutIfNeeded()
        XCTAssertEqual(panel.frame, CGRect(x: 0, y: 367, width: 375, height: 300))

        container.bounds.size = CGSize(width: 1194, height: 834)
        placement.update(for: UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceIdiom: .phone), UITraitCollection(horizontalSizeClass: .regular)
        ]))
        container.layoutIfNeeded()
        XCTAssertEqual(panel.frame, CGRect(x: 0, y: 534, width: 1194, height: 300))
    }

    func testIPhoneSheetsKeepTheConstraintsOfTheirAnimator() {
        let sheet = UIViewController()
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: sheet, presenting: UIViewController(), configuration: .fearless
        )
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        container.addSubview(sheet.view)
        presentation.layoutPreferredContent(in: container)
        XCTAssertTrue(container.constraints.isEmpty)
        XCTAssertTrue(sheet.view.translatesAutoresizingMaskIntoConstraints)
    }

    func testScrollingSheetAlertIsPresentedAtFullHeight() throws {
        let alert = SheetAletViewController(viewModel: SheetAlertPresentableViewModel(
            title: "Warning", message: "Message", actions: [], closeAction: nil, scrollableContent: true
        ))
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: alert, presenting: UIViewController(), configuration: .fearless
        )
        let container = IPadResizableContainer(frame: CGRect(x: 0, y: 0, width: 1194, height: 834))
        container.addSubview(alert.view)
        presentation.layoutPreferredContent(in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(alert.view.frame, cardFrame(width: 560, filling: container))
    }

    /// A centered card that fills the sheet guide less its margins. On iPad the guide is the
    /// corner-adapted safe area, whose insets the iOS release decides (none on iOS 27.0, some at
    /// the top and bottom on iOS 26), so the expected frame is derived from them.
    private func cardFrame(width: CGFloat, filling container: UIView) -> CGRect {
        let insets = AdaptiveLayout.contentInsets(in: container)
        let margin = AdaptiveLayout.sheetMargin
        return CGRect(
            x: insets.left + (container.bounds.width - insets.left - insets.right - width) / 2,
            y: insets.top + margin,
            width: width,
            height: container.bounds.height - insets.top - insets.bottom - 2 * margin
        )
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

// MARK: - Large phone windows (a foldable iPhone's inner screen)

/// Phone traits for a window that is or is not a large phone window, with the size classes a test wants.
@available(iOS 17.0, *)
private func phoneTraits(
    large: Bool,
    horizontal: UIUserInterfaceSizeClass = .compact,
    vertical: UIUserInterfaceSizeClass = .regular
) -> UITraitCollection {
    UITraitCollection { traits in
        traits.userInterfaceIdiom = .phone
        traits.horizontalSizeClass = horizontal
        traits.verticalSizeClass = vertical
        traits[LargePhoneWindowTrait.self] = large
    }
}

/// Sets phone traits, large or not, on a controller the way `FearlessWindow` sets them on itself: as explicit
/// overrides. (A merged `traitsFrom:` collection or an override trait collection drops the custom trait, and an
/// override trait collection does not clear it again.)
@available(iOS 17.0, *)
private func applyPhoneTraits(to controller: UIViewController, large: Bool) {
    controller.traitOverrides.userInterfaceIdiom = .phone
    controller.traitOverrides.horizontalSizeClass = .compact
    controller.traitOverrides[LargePhoneWindowTrait.self] = large
    controller.updateTraitsIfNeeded()
}

/// A container reporting phone traits, large or not, without a foldable simulator.
private final class LargePhoneContainer: UIView {
    var isLarge = false
    override var traitCollection: UITraitCollection {
        guard #available(iOS 17.0, *) else { return super.traitCollection }
        let large = isLarge
        return super.traitCollection.modifyingTraits { traits in
            traits.userInterfaceIdiom = .phone
            traits.horizontalSizeClass = .compact
            traits[LargePhoneWindowTrait.self] = large
        }
    }
}

private func liveWindowScene() throws -> UIWindowScene {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
}

final class LargePhoneWindowLayoutTests: XCTestCase {
    private let regularPad = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: .pad), UITraitCollection(horizontalSizeClass: .regular)
    ])
    private let compactPad = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: .pad), UITraitCollection(horizontalSizeClass: .compact)
    ])

    func testOnlyAPhoneWindowAsLargeAsASmallIPadIsALargePhoneWindow() {
        let slabIPhones: [CGSize] = [
            CGSize(width: 320, height: 568), CGSize(width: 375, height: 667), CGSize(width: 390, height: 844),
            CGSize(width: 402, height: 874), CGSize(width: 430, height: 932), CGSize(width: 440, height: 956)
        ]
        for size in slabIPhones {
            XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: size, idiom: .phone), "portrait \(size)")
            let landscape = CGSize(width: size.height, height: size.width)
            XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: landscape, idiom: .phone), "landscape \(size)")
        }
        // A foldable's outer screen, its inner screen either way round, and half of the inner screen.
        XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 466, height: 678), idiom: .phone))
        XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 678, height: 466), idiom: .phone))
        XCTAssertTrue(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 669, height: 951), idiom: .phone))
        XCTAssertTrue(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 951, height: 669), idiom: .phone))
        XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 465, height: 669), idiom: .phone))
        // iPad windows keep their own rules whatever their size.
        XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 1194, height: 834), idiom: .pad))
        XCTAssertFalse(AdaptiveLayout.isLargePhoneWindow(size: CGSize(width: 744, height: 1133), idiom: .pad))
    }

    func testIPhoneAndIPadDecisionsAreUnchanged() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let portraitPhone = phoneTraits(large: false)
        // A Plus or Pro Max in landscape is regular width with a compact height.
        let landscapeProMax = phoneTraits(large: false, horizontal: .regular, vertical: .compact)
        for traits in [portraitPhone, landscapeProMax, UITraitCollection(userInterfaceIdiom: .phone)] {
            XCTAssertFalse(AdaptiveLayout.isRegularWidth(traits))
            XCTAssertFalse(AdaptiveLayout.usesAdaptiveLayout(traits))
            XCTAssertFalse(AdaptiveLayout.showsColumns(in: 956, traits: traits))
            XCTAssertFalse(AdaptiveLayout.sheetHeightsGiveWay(idiom: .phone, windowTraits: traits))
            XCTAssertTrue(
                ModalSheetBlurPresentationFactory.forPicker(configuration: .fearless, idiom: .phone, windowTraits: traits)
                    is ModalSheetPresentationFactory
            )
            let screen = UIViewController()
            screen.applyAdaptiveContentColumn(containerWidth: 956, containerSafeArea: .zero, traits: traits)
            XCTAssertEqual(screen.additionalSafeAreaInsets, .zero)
        }
        XCTAssertTrue(AdaptiveLayout.isRegularWidth(regularPad))
        XCTAssertFalse(AdaptiveLayout.isRegularWidth(compactPad))
        XCTAssertTrue(AdaptiveLayout.usesAdaptiveLayout(regularPad))
        XCTAssertTrue(AdaptiveLayout.usesAdaptiveLayout(compactPad))
        XCTAssertTrue(AdaptiveLayout.sheetHeightsGiveWay(idiom: .pad, windowTraits: compactPad))
        XCTAssertTrue(
            ModalSheetBlurPresentationFactory.forPicker(configuration: .fearless, idiom: .pad, windowTraits: compactPad)
                is ModalSheetBlurPresentationFactory
        )
        XCTAssertFalse(AdaptiveLayout.keepsHorizontalBars(idiom: .pad))
        XCTAssertTrue(AdaptiveLayout.keepsHorizontalBars(idiom: .phone))
    }

    func testALargePhoneWindowIsRegularWidthWhateverItsSizeClasses() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        for horizontal in [UIUserInterfaceSizeClass.compact, .regular] {
            for vertical in [UIUserInterfaceSizeClass.compact, .regular] {
                let traits = phoneTraits(large: true, horizontal: horizontal, vertical: vertical)
                XCTAssertTrue(AdaptiveLayout.isRegularWidth(traits))
                XCTAssertTrue(AdaptiveLayout.usesAdaptiveLayout(traits))
            }
        }
        let large = phoneTraits(large: true)
        XCTAssertTrue(AdaptiveLayout.showsColumns(in: 951, traits: large))
        XCTAssertFalse(AdaptiveLayout.showsColumns(in: 669, traits: large))
        XCTAssertTrue(AdaptiveLayout.sheetHeightsGiveWay(idiom: .phone, windowTraits: large))
        XCTAssertTrue(
            ModalSheetBlurPresentationFactory.forPicker(configuration: .fearless, idiom: .phone, windowTraits: large)
                is ModalSheetBlurPresentationFactory
        )
    }

    func testPhoneScreensTakeTheContentColumnInALargePhoneWindow() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let large = phoneTraits(large: true)
        let screen = UIViewController()
        screen.applyAdaptiveContentColumn(containerWidth: 951, containerSafeArea: .zero, traits: large)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 115)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 115)
        screen.applyAdaptiveContentColumn(containerWidth: 669, containerSafeArea: .zero, traits: large)
        XCTAssertEqual(screen.additionalSafeAreaInsets, .zero)
        screen.applyAdaptiveContentColumn(containerWidth: 951, containerSafeArea: .zero, traits: large)
        screen.applyAdaptiveContentColumn(containerWidth: 466, containerSafeArea: .zero, traits: phoneTraits(large: false))
        XCTAssertEqual(screen.additionalSafeAreaInsets, .zero)

        let wide = ToggleFullWidthScreen()
        wide.applyAdaptiveContentColumn(containerWidth: 951, containerSafeArea: .zero, traits: large)
        XCTAssertEqual(wide.additionalSafeAreaInsets, .zero)
        wide.fullWidth = false
        wide.applyAdaptiveContentColumn(containerWidth: 951, containerSafeArea: .zero, traits: large)
        XCTAssertEqual(wide.additionalSafeAreaInsets.left, 115)
        XCTAssertEqual(AdaptiveLayout.sheetCardWidth(containerWidth: 669), AdaptiveLayout.sheetWidth)
    }

    func testWindowPublishesALargePhoneWindowFromItsOwnSize() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let window = try FearlessWindow(windowScene: liveWindowScene())
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func layOut(width: CGFloat, height: CGFloat) -> Bool {
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            window.setNeedsLayout()
            window.layoutIfNeeded()
            return root.traitCollection.isLargePhoneWindow
        }
        XCTAssertTrue(layOut(width: 951, height: 669))
        XCTAssertTrue(window.traitCollection.isLargePhoneWindow)
        XCTAssertTrue(AdaptiveLayout.isRegularWidth(root.view.traitCollection))
        // A plain root such as the PIN pad centres itself in the column.
        let horizontalSafeArea = window.safeAreaInsets.left + window.safeAreaInsets.right
        XCTAssertEqual(
            root.additionalSafeAreaInsets.left,
            AdaptiveLayout.columnInset(containerWidth: 951 - horizontalSafeArea)
        )
        XCTAssertTrue(layOut(width: 669, height: 951))
        XCTAssertFalse(layOut(width: 466, height: 678))
        XCTAssertEqual(root.additionalSafeAreaInsets, .zero)
        XCTAssertFalse(layOut(width: 402, height: 874))
        XCTAssertFalse(layOut(width: 956, height: 440))
        XCTAssertTrue(layOut(width: 951, height: 669))
        window.traitOverrides.userInterfaceIdiom = .pad
        XCTAssertFalse(layOut(width: 1194, height: 834))
    }

    func testSceneFollowsTheDeviceOnlyInALargePhoneWindow() {
        let portraitOnly: [CGSize] = [
            CGSize(width: 402, height: 874), CGSize(width: 440, height: 956), CGSize(width: 956, height: 440),
            CGSize(width: 466, height: 678)
        ]
        for size in portraitOnly {
            XCTAssertEqual(SceneDelegate.supportedOrientations(idiom: .phone, windowSize: size), .portrait, "\(size)")
        }
        XCTAssertEqual(SceneDelegate.supportedOrientations(idiom: .phone, windowSize: CGSize(width: 669, height: 951)), .all)
        XCTAssertEqual(SceneDelegate.supportedOrientations(idiom: .phone, windowSize: CGSize(width: 951, height: 669)), .all)
        XCTAssertEqual(SceneDelegate.supportedOrientations(idiom: .pad, windowSize: CGSize(width: 375, height: 600)), .all)
        XCTAssertEqual(SceneDelegate.supportedOrientations(idiom: .pad, windowSize: CGSize(width: 1194, height: 834)), .all)
    }

    func testSettingsShowColumnsInALargePhoneWindowAndReturnToThePhoneList() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let presenter = IPadProfilePresenterSpy()
        let controller = ProfileViewController(
            presenter: presenter, iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        let host = host(controller, width: 951, height: 669, large: true)
        controller.didReceive(state: .loaded(IPadProfileFixture.model()))
        controller.rootView.layoutIfNeeded()
        XCTAssertTrue(controller.rootView.usesColumns)
        XCTAssertFalse(controller.rootView.secondaryTableView.isHidden)
        XCTAssertEqual(controller.numberOfSections(in: controller.rootView.secondaryTableView), 5)

        resize(controller, in: host, width: 466, height: 678, large: false)
        XCTAssertFalse(controller.rootView.usesColumns)
        XCTAssertTrue(controller.rootView.secondaryTableView.isHidden)
        XCTAssertEqual(controller.rootView.tableView.frame, controller.rootView.bounds)
        XCTAssertEqual(controller.rootView.tableView.contentInsetAdjustmentBehavior, .automatic)
        XCTAssertEqual(controller.numberOfSections(in: controller.rootView.tableView), 9)
        controller.tableView(controller.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 5))
        XCTAssertEqual(presenter.options, [.currency])

        resize(controller, in: host, width: 669, height: 951, large: true)
        XCTAssertFalse(controller.rootView.usesColumns)
        XCTAssertEqual(controller.rootView.tableView.contentInsetAdjustmentBehavior, .never)
        resize(controller, in: host, width: 466, height: 678, large: false)
        XCTAssertEqual(controller.rootView.tableView.contentInsetAdjustmentBehavior, .automatic)
    }

    func testWalletSplitsBalanceAndListInALargePhoneWindow() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let controller = UIViewController()
        let layout = WalletMainContainerViewLayout(frame: .zero)
        controller.view = layout
        let parent = host(controller, width: 951, height: 669, large: true)
        let header = layout.headerScrollView
        let list = layout.pageViewControllerContainer
        XCTAssertTrue(list.superview === layout)
        XCTAssertGreaterThanOrEqual(list.frame.minX, header.frame.maxX)

        resize(controller, in: parent, width: 669, height: 951, large: true)
        let content = layout.contentView
        XCTAssertGreaterThanOrEqual(
            list.convert(list.bounds, to: layout).minY,
            content.convert(content.bounds, to: layout).maxY
        )

        XCTAssertTrue(list.superview === header, "in the column the list scrolls with the header as one page")

        resize(controller, in: parent, width: 466, height: 678, large: false)
        XCTAssertTrue(list.superview === header)
        XCTAssertEqual(header.frame.width, layout.bounds.width)
    }

    @available(iOS 17.0, *)
    private func host(_ child: UIViewController, width: CGFloat, height: CGFloat, large: Bool) -> UIViewController {
        let host = UIViewController()
        host.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.addChild(child)
        child.view.frame = host.view.bounds
        host.view.addSubview(child.view)
        child.didMove(toParent: host)
        applyPhoneTraits(to: child, large: large)
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
        child.view.layoutIfNeeded()
        return host
    }

    @available(iOS 17.0, *)
    private func resize(_ child: UIViewController, in host: UIViewController, width: CGFloat, height: CGFloat, large: Bool) {
        host.view.frame.size = CGSize(width: width, height: height)
        applyPhoneTraits(to: child, large: large)
        child.view.frame = host.view.bounds
        child.view.setNeedsLayout()
        child.view.layoutIfNeeded()
        child.view.layoutIfNeeded()
    }
}

private final class ToggleFullWidthScreen: UIViewController, AdaptiveFullWidthContent {
    var fullWidth = true
    var usesFullAdaptiveWidth: Bool {
        fullWidth
    }
}

final class LargePhoneSheetTests: XCTestCase {
    func testPhoneSheetBecomesACardWhenTheWindowGrowsAndABottomSheetWhenItFolds() {
        let sheet = UIViewController()
        sheet.view.layer.cornerRadius = 20
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: sheet, presenting: UIViewController(), configuration: .fearless
        )
        let container = LargePhoneContainer(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        container.addSubview(sheet.view)
        sheet.view.frame = container.bounds
        sheet.view.heightAnchor.constraint(equalToConstant: 260).isActive = true
        ModalSheetBlurPresentationAppearanceAnimator.pinBottomSheet(sheet.view, in: container, fillsHeight: false)
        let pins = container.constraints.filter {
            $0.identifier == ModalSheetBlurPresentationAppearanceAnimator.bottomSheetConstraintLabel
        }
        XCTAssertEqual(pins.count, 3)

        presentation.layoutPreferredContent(in: container)
        container.layoutIfNeeded()
        XCTAssertTrue(pins.allSatisfy(\.isActive), "a compact phone sheet keeps its animator's constraints")
        XCTAssertEqual(sheet.view.frame.size, CGSize(width: 466, height: 260))
        XCTAssertEqual(sheet.view.frame.maxY, 678)

        container.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        container.isLarge = true
        presentation.layoutPreferredContent(in: container)
        container.layoutIfNeeded()
        XCTAssertFalse(pins.contains(where: \.isActive))
        XCTAssertEqual(sheet.view.frame.width, AdaptiveLayout.sheetWidth)
        XCTAssertEqual(sheet.view.center.x, 475.5, accuracy: 0.5)
        XCTAssertEqual(sheet.view.center.y, 334.5, accuracy: 0.5)
        XCTAssertEqual(sheet.view.layer.cornerRadius, AdaptiveLayout.sheetCornerRadius)

        container.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        container.isLarge = false
        presentation.layoutPreferredContent(in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(sheet.view.frame, CGRect(x: 0, y: 418, width: 466, height: 260))
        XCTAssertEqual(sheet.view.layer.cornerRadius, 20)
        XCTAssertTrue(sheet.view.superview === container)
    }

    func testSheetPresentedInALargePhoneWindowIsACardFromTheStart() {
        let sheet = UIViewController()
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: sheet, presenting: UIViewController(), configuration: .fearless
        )
        let container = LargePhoneContainer(frame: CGRect(x: 0, y: 0, width: 669, height: 951))
        container.isLarge = true
        container.addSubview(sheet.view)
        sheet.view.heightAnchor.constraint(equalToConstant: 300).isActive = true
        presentation.layoutPreferredContent(in: container)
        container.layoutIfNeeded()
        XCTAssertEqual(sheet.view.frame.size, CGSize(width: 560, height: 300))
        XCTAssertEqual(sheet.view.center.x, 334.5, accuracy: 0.5)
        XCTAssertEqual(sheet.view.center.y, 475.5, accuracy: 0.5)
    }

    func testPickerIsACardInALargePhoneWindowAndABottomSheetWhenFolded() {
        let picker = UIViewController()
        picker.preferredContentSize = CGSize(width: 0, height: 300)
        let presentation = ModalSheetBlurPresentationController(
            presentedViewController: picker, presenting: UIViewController(),
            configuration: .fearless, usesPreferredContentSize: true
        )
        let container = LargePhoneContainer(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        container.isLarge = true
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame, CGRect(x: 195.5, y: 184.5, width: 560, height: 300))
        XCTAssertEqual(picker.view.layer.cornerRadius, AdaptiveLayout.sheetCornerRadius)

        container.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        container.isLarge = false
        presentation.layoutPreferredContent(in: container)
        XCTAssertEqual(picker.view.frame, CGRect(x: 0, y: 378, width: 466, height: 300))
        XCTAssertEqual(picker.view.layer.cornerRadius, 0)
    }

    func testWarningAlertBecomesACardWhenTheWindowGrows() throws {
        let presenter = CovJMxWarningPresenterSpy()
        let controller = WarningAlertViewController(presenter: presenter)
        controller.loadViewIfNeeded()
        let container = LargePhoneContainer(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        let from = UIViewController()
        container.addSubview(from.view)
        let context = CovJMxTransitionContext(container: container, from: from, to: controller)
        WarningAlertPresentAnimator().animateTransition(using: context)
        let pins = container.constraints.filter { $0.identifier == WarningAlertPresentAnimator.bottomSheetConstraintLabel }
        XCTAssertEqual(pins.count, 3)
        controller.viewWillLayoutSubviews()
        XCTAssertTrue(pins.allSatisfy(\.isActive))

        container.frame.size = CGSize(width: 951, height: 669)
        container.isLarge = true
        controller.viewWillLayoutSubviews()
        XCTAssertFalse(pins.contains(where: \.isActive))
        XCTAssertEqual(controller.view.layer.cornerRadius, AdaptiveLayout.sheetCornerRadius)
        XCTAssertTrue(CovJWait.until(timeout: 3) { context.completions == [true] })
    }
}

private extension FearlessWindow {
    /// Keep the physical simulator hinge from racing the posture and division regions supplied by a test.
    func useSimulatedHinge() {
        setNeedsLayout()
        layoutIfNeeded()
        if #available(iOS 27.1, *) {
            interactions.filter { $0 is UIHingeInteraction }.forEach(removeInteraction)
        }
    }
}

final class LargePhoneTabBarTests: XCTestCase {
    /// iOS 27 lays a phone's tab items out itself across the whole bar, whatever `itemPositioning` says, so in a large
    /// phone window the capsule stays around the system's items. From iOS 26 the system centres its selection in a
    /// glass capsule of its own, so the drawn one lies exactly on it.
    func testLargePhoneWindowKeepsTheCapsuleAroundTheSystemItems() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let controllers = MainTabBarDestination.allCases.map { _ in
            UINavigationController(rootViewController: UIViewController()) as UIViewController
        }
        let tabBar = MainTabBarViewController(
            viewControllers: controllers, presenter: AdaptiveTabsPresenterStub(),
            localizationManager: LocalizationManager.shared, idiom: .phone
        )
        let window = try FearlessWindow(windowScene: liveWindowScene())
        window.rootViewController = tabBar
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        for size in [CGSize(width: 402, height: 874), CGSize(width: 951, height: 669), CGSize(width: 466, height: 678)] {
            window.frame = CGRect(origin: .zero, size: size)
            window.setNeedsLayout()
            window.layoutIfNeeded()
            tabBar.view.setNeedsLayout()
            tabBar.view.layoutIfNeeded()
            let bar = tabBar.tabBar
            let background = try XCTUnwrap(bar.subviews.compactMap { $0 as? TabBarBackgroundView }.first)
            background.layoutIfNeeded()
            let drawnCapsule = background.surface.frame
            // UIKit's own frames carry rounding noise on some widths.
            let capsule = drawnCapsule.insetBy(dx: -0.01, dy: -0.01)
            if #available(iOS 26.0, *) {
                let system = try XCTUnwrap(TabBarBackgroundView.systemCapsuleFrame(in: bar), "\(size)")
                XCTAssertEqual(drawnCapsule.midX, system.midX, accuracy: 0.01, "\(size)")
                XCTAssertEqual(drawnCapsule.midY, system.midY, accuracy: 0.01, "\(size)")
                XCTAssertEqual(drawnCapsule.width, system.width, accuracy: 0.01, "\(size)")
                XCTAssertEqual(drawnCapsule.height, system.height, accuracy: 0.01, "\(size)")
                XCTAssertEqual(background.rim.cornerRadiusValue, system.height / 2, "\(size)")
            } else {
                XCTAssertNil(TabBarBackgroundView.systemCapsuleFrame(in: bar), "\(size)")
                XCTAssertEqual(
                    drawnCapsule, TabBarBackgroundView.capsuleFrame(in: bar.bounds, bottomInset: bar.safeAreaInsets.bottom)
                )
                XCTAssertLessThanOrEqual(drawnCapsule.minX, 12, "\(size)")
                XCTAssertEqual(background.rim.cornerRadiusValue, FWSunlit.Radius.tabBar, "\(size)")
            }
            XCTAssertEqual(window.traitCollection.isLargePhoneWindow, size.width == 951, "\(size)")
            let systemViews = bar.subviews.filter {
                !TabBarBackgroundView.isDrawnByApp($0) && !$0.isHidden
            }
            for view in systemViews where view.frame.width < bar.bounds.width {
                // Older UIKit gives the first and last buttons full-width hit regions.
                // Their visible titles and icons still belong inside the drawn capsule.
                let artwork = view is UIControl ? view.subviews.filter {
                    !$0.isHidden && ($0 is UILabel || $0 is UIImageView)
                } : [view]
                XCTAssertGreaterThanOrEqual(view.frame.midX, capsule.minX)
                XCTAssertLessThanOrEqual(view.frame.midX, capsule.maxX)
                for element in artwork {
                    let frame = element.convert(element.bounds, to: bar)
                    XCTAssertGreaterThanOrEqual(frame.minX, capsule.minX, "\(size) \(type(of: element))")
                    XCTAssertLessThanOrEqual(frame.maxX, capsule.maxX, "\(size) \(type(of: element))")
                }
            }
            // The drawn bar on this runtime, for the lane notes.
            let drawn = describe(bar, in: bar)
            print("large-phone tab bar", size, window.traitCollection.isLargePhoneWindow, drawn)
        }
    }

    /// From iOS 26 the selected tab's glow lies on the item the system drew and its gold dot shows under the title, in
    /// front of the glass; at first layout, after every tab change and in either layout direction. Large phone windows
    /// give assistive technologies the same item frames.
    func testEveryTabShowsItsGlowAndAClearDotOnTheSystemItem() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("The system draws its own selection from iOS 26") }
        for (width, direction) in [
            (CGFloat(402), UISemanticContentAttribute.forceLeftToRight), (402, .forceRightToLeft), (951, .forceLeftToRight)
        ] {
            let controllers = MainTabBarDestination.allCases.map { destination -> UIViewController in
                let controller = UINavigationController(rootViewController: UIViewController())
                controller.tabBarItem = MainTabBarViewFactory.createTabBarItem(for: destination)
                return controller
            }
            let tabs = MainTabBarViewController(
                viewControllers: controllers, presenter: AdaptiveTabsPresenterStub(),
                localizationManager: LocalizationManager.shared, idiom: .phone
            )
            let window = try FearlessWindow(windowScene: liveWindowScene())
            window.frame = CGRect(x: 0, y: 0, width: width, height: 874)
            tabs.tabBar.semanticContentAttribute = direction
            window.rootViewController = tabs
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            window.layoutIfNeeded()
            let bar = tabs.tabBar
            let well = try XCTUnwrap(bar.subviews.compactMap { $0 as? FWTabWellView }.first)
            for destination in [MainTabBarDestination.portfolio, .settings, .crossChain, .defi, .polkaswap, .portfolio] {
                let name = "\(destination) \(width) \(direction.rawValue)"
                if tabs.selectedDestination != destination { tabs.select(destination: destination) }
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                XCTAssertEqual(well.alpha, destination == .polkaswap ? 0 : 1, name)
                XCTAssertEqual(well.dotView.alpha, well.alpha, name)
                guard destination != .polkaswap else { continue }
                let item = try XCTUnwrap(
                    TabBarSunlitWell.systemItemFrame(in: bar, index: destination.rawValue), name
                )
                XCTAssertEqual(well.center.x, item.midX, accuracy: 0.5, name)
                XCTAssertEqual(well.center.y, item.midY, accuracy: 0.5, name)
                let front = try XCTUnwrap(bar.subviews.firstIndex(of: well.dotView), name)
                for (index, view) in bar.subviews.enumerated() where !TabBarBackgroundView.isDrawnByApp(view) {
                    XCTAssertLessThan(index, front, name)
                }
                let dot = well.dot.convert(well.dot.bounds, to: bar)
                XCTAssertTrue(item.contains(dot), "\(name): \(dot) outside \(item)")
                for artwork in artwork(in: bar) where artwork.width > 2 {
                    XCTAssertFalse(artwork.intersects(dot), "\(name): \(dot) on \(artwork)")
                }
                let mirrored = direction == .forceRightToLeft
                XCTAssertEqual(item.midX < bar.bounds.midX, (destination.rawValue < 2) != mirrored, name)
                if window.traitCollection.isLargePhoneWindow {
                    tabs.view.setNeedsLayout()
                    tabs.view.layoutIfNeeded()
                    let element = try XCTUnwrap(
                        bar.accessibilityElements?[safe: destination.rawValue] as? TabBarAccessibilityElement, name
                    )
                    let spoken = element.accessibilityFrameInContainerSpace
                    XCTAssertEqual(spoken.midX, item.midX, accuracy: 0.5, name)
                    XCTAssertEqual(spoken.width, item.width, accuracy: 0.5, name)
                }
            }
        }
    }

    /// The frames of the titles and icons the system draws in the bar.
    private func artwork(in bar: UITabBar) -> [CGRect] {
        func visit(_ view: UIView) -> [CGRect] {
            view.subviews.filter { !$0.isHidden && !TabBarBackgroundView.isDrawnByApp($0) }.flatMap { subview -> [CGRect] in
                subview is UILabel || subview is UIImageView
                    ? [subview.convert(subview.bounds, to: bar)] : visit(subview)
            }
        }
        return visit(bar)
    }

    func testRaisedTabAndItsTouchTargetAvoidTheHingeAndRecenterWhenOpened() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let controllers = MainTabBarDestination.allCases.map { _ in UIViewController() }
        let tabs = MainTabBarViewController(
            viewControllers: controllers, presenter: AdaptiveTabsPresenterStub(),
            localizationManager: LocalizationManager.shared, idiom: .phone
        )
        let window = try FearlessWindow(windowScene: liveWindowScene())
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        let crease = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        window.useSimulatedHinge()
        window.divisionRegions = { [weak window] view in
            [AdaptiveFoldRegion(frame: view.convert(crease, from: window), isActive: true)]
        }
        window.hingePosture = .halfOpen
        window.setNeedsLayout()
        window.layoutIfNeeded()
        tabs.view.layoutIfNeeded()
        let button = try XCTUnwrap(tabs.tabBar.accessibilityElements?[safe: 2] as? UIButton)
        let frame = button.convert(button.bounds, to: window)
        let foldedBar = tabs.tabBar.convert(tabs.tabBar.bounds, to: window)
        XCTAssertFalse(crease.intersects(foldedBar))
        XCTAssertGreaterThanOrEqual(foldedBar.width, 450)
        XCTAssertTrue(foldedBar.contains(CGPoint(x: frame.midX, y: foldedBar.midY)))
        XCTAssertFalse(crease.intersects(frame))
        XCTAssertEqual(button.accessibilityLabel, "Polkaswap")
        let touch = try XCTUnwrap(window.hitTest(CGPoint(x: frame.midX, y: frame.minY + 8), with: nil) as? UIControl)
        touch.sendActions(for: .touchUpInside)
        XCTAssertEqual(tabs.selectedIndex, MainTabBarDestination.polkaswap.rawValue)
        window.hingePosture = .open
        window.layoutIfNeeded()
        tabs.view.layoutIfNeeded()
        XCTAssertEqual(tabs.tabBar.bounds.width, window.bounds.width, accuracy: 1)
        XCTAssertEqual(button.center.x, tabs.tabBar.bounds.midX, accuracy: 1)
    }

    /// Class names, accessibility labels and frames of the bar's views three levels down.
    private func describe(_ view: UIView, in bar: UIView, depth: Int = 0) -> [String] {
        guard depth < 3 else { return [] }
        return view.subviews.flatMap { subview -> [String] in
            let frame = subview.convert(subview.bounds, to: bar).integral
            let line = "\(depth) \(type(of: subview)) \(subview.accessibilityLabel ?? "-") \(frame)"
            return [line] + describe(subview, in: bar, depth: depth + 1)
        }
    }
}

// MARK: - Half open (a foldable iPhone's hinge partly open)

final class HalfOpenFoldLayoutTests: XCTestCase {
    /// A book-style fold down the middle of a 951 x 669 inner screen, margins included.
    private let bookFold = CGRect(x: 470, y: 0, width: 11, height: 669)
    /// A laptop-style fold across a 669 x 951 inner screen.
    private let laptopFold = CGRect(x: 0, y: 470, width: 669, height: 11)

    func testOnlyAnActiveRegionDividesAndOnlyWhileHalfOpen() {
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        let active = AdaptiveFoldRegion(frame: bookFold, isActive: true)
        let inactive = AdaptiveFoldRegion(frame: bookFold, isActive: false)
        XCTAssertEqual(AdaptiveFold.dividing(bounds, regions: [active], posture: .halfOpen), AdaptiveFold(frame: bookFold))
        for posture in [AdaptiveHingePosture.unknown, .closed, .open] {
            XCTAssertNil(AdaptiveFold.dividing(bounds, regions: [active], posture: posture), "\(posture)")
        }
        XCTAssertNil(AdaptiveFold.dividing(bounds, regions: [inactive], posture: .halfOpen))
        XCTAssertNil(AdaptiveFold.dividing(bounds, regions: [], posture: .halfOpen))
        let elsewhere = AdaptiveFoldRegion(frame: CGRect(x: 2000, y: 0, width: 11, height: 669), isActive: true)
        XCTAssertNil(AdaptiveFold.dividing(bounds, regions: [elsewhere], posture: .halfOpen))
        XCTAssertEqual(
            AdaptiveFold.dividing(bounds, regions: [inactive, active], posture: .halfOpen),
            AdaptiveFold(frame: bookFold)
        )
    }

    func testFoldSidesAndTheSideOnePaneTakes() {
        let book = AdaptiveFold(frame: bookFold)
        let screen = CGRect(x: 0, y: 0, width: 951, height: 669)
        XCTAssertTrue(book.isVertical)
        XCTAssertTrue(book.crosses(screen))
        XCTAssertFalse(book.crosses(CGRect(x: 500, y: 0, width: 400, height: 669)))
        let sides = book.sides(of: screen)
        XCTAssertEqual(sides.first, CGRect(x: 0, y: 0, width: 470, height: 669))
        XCTAssertEqual(sides.second, CGRect(x: 481, y: 0, width: 470, height: 669))
        XCTAssertEqual(book.contentSide(of: screen), sides.second, "equal sides: the trailing one")
        XCTAssertEqual(book.contentSide(of: screen, layoutDirection: .rightToLeft), sides.first)
        let offCentre = AdaptiveFold(frame: CGRect(x: 520, y: 0, width: 11, height: 669))
        XCTAssertEqual(offCentre.contentSide(of: screen), CGRect(x: 0, y: 0, width: 520, height: 669))

        let laptop = AdaptiveFold(frame: laptopFold)
        let tall = CGRect(x: 0, y: 0, width: 669, height: 951)
        XCTAssertFalse(laptop.isVertical)
        XCTAssertEqual(laptop.contentSide(of: tall), CGRect(x: 0, y: 481, width: 669, height: 470))
    }

    func testNavigationTitleAndBackButtonStayOnOnePaneAndRestoreOnOpening() throws {
        let parent = UIViewController()
        parent.title = "Wallet"
        let swap = UIViewController()
        swap.title = "Swap"
        let navigation = FearlessNavigationController(rootViewController: parent)
        navigation.setViewControllers([parent, swap], animated: false)

        try withHalfOpenWindow(root: navigation, fold: bookFold) {
            let window = try XCTUnwrap(navigation.view.window as? FearlessWindow)
            let bar = navigation.navigationBar
            let folded = bar.convert(bar.bounds, to: window)
            XCTAssertGreaterThanOrEqual(folded.minX, bookFold.maxX)
            XCTAssertGreaterThanOrEqual(folded.width, 460)
            XCTAssertTrue(bar.topItem === swap.navigationItem)
            XCTAssertTrue(bar.backItem === parent.navigationItem)

            window.hingePosture = .open
            window.layoutIfNeeded()
            navigation.view.setNeedsLayout()
            navigation.view.layoutIfNeeded()
            XCTAssertEqual(bar.bounds.width, navigation.view.bounds.width, accuracy: 1)
            XCTAssertTrue(navigation.topViewController === swap)
        }
    }

    func testColumnMovesBesideAVerticalFoldOnly() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let large = phoneTraits(large: true)
        let screen = UIViewController()
        screen.applyAdaptiveContentColumn(
            containerWidth: 951, containerSafeArea: .zero, traits: large, fold: AdaptiveFold(frame: bookFold)
        )
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 481)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 0)

        screen.applyAdaptiveContentColumn(
            containerWidth: 951, containerSafeArea: .zero, traits: large,
            fold: AdaptiveFold(frame: CGRect(x: 0, y: 330, width: 951, height: 11))
        )
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 115)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 115)

        screen.applyAdaptiveContentColumn(containerWidth: 951, containerSafeArea: .zero, traits: large, fold: nil)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, 115)

        let wide = CGRect(x: 0, y: 0, width: 1400, height: 1)
        let insets = AdaptiveLayout.columnInsets(
            in: wide, avoiding: AdaptiveFold(frame: CGRect(x: 600, y: 0, width: 10, height: 900))
        )
        XCTAssertEqual(insets?.left, 645)
        XCTAssertEqual(insets?.right, 35)
    }

    func testCardsSitOnOneSideOfTheFold() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let book = AdaptiveFold(frame: bookFold)
        let card = try XCTUnwrap(AdaptiveLayout.cardFrame(
            height: 300, in: CGRect(x: 0, y: 0, width: 951, height: 669), avoiding: book
        ))
        XCTAssertEqual(card, CGRect(x: 505, y: 184.5, width: 422, height: 300))
        let laptop = AdaptiveFold(frame: laptopFold)
        let tall = CGRect(x: 0, y: 0, width: 669, height: 951)
        XCTAssertEqual(
            AdaptiveLayout.cardFrame(height: 300, in: tall, avoiding: laptop),
            CGRect(x: 54.5, y: 566, width: 560, height: 300)
        )
        XCTAssertNil(AdaptiveLayout.cardFrame(height: 600, in: tall, avoiding: laptop), "too tall for the lower half")
        XCTAssertNil(AdaptiveLayout.cardFrame(height: 300, in: tall, avoiding: nil))

        let sheet = UIView()
        let container = LargePhoneContainer(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        container.isLarge = true
        container.addSubview(sheet)
        sheet.heightAnchor.constraint(equalToConstant: 260).isActive = true
        let layout = AdaptiveSheetLayout()
        layout.apply(to: sheet, in: container, fold: book)
        container.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(sheet.frame.minX, bookFold.maxX)
        XCTAssertEqual(sheet.frame.width, 422, accuracy: 0.5)
        XCTAssertEqual(sheet.center.x, 716, accuracy: 0.5)

        layout.apply(to: sheet, in: container, fold: nil)
        container.layoutIfNeeded()
        XCTAssertEqual(sheet.frame.width, AdaptiveLayout.sheetWidth)
        XCTAssertEqual(sheet.center.x, 475.5, accuracy: 0.5)

        container.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        layout.apply(to: sheet, in: container, fold: laptop)
        container.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(sheet.frame.minY, laptopFold.maxY)
        XCTAssertEqual(sheet.center.y, 716, accuracy: 0.5)
    }

    func testWindowDividesOnlyWhileTheHingeIsHalfOpen() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let window = try FearlessWindow(windowScene: liveWindowScene())
        let screen = UIViewController()
        let navigation = FearlessNavigationController(rootViewController: screen)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let fold = bookFold
        window.useSimulatedHinge()
        window.divisionRegions = { view in
            [AdaptiveFoldRegion(frame: window.convert(fold, to: view), isActive: true)]
        }
        func layOut() {
            window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
            window.setNeedsLayout()
            window.layoutIfNeeded()
            navigation.view.setNeedsLayout()
            navigation.view.layoutIfNeeded()
        }
        layOut()
        let safeArea = window.safeAreaInsets
        let symmetric = AdaptiveLayout.columnInset(containerWidth: 951 - safeArea.left - safeArea.right)
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, symmetric)
        XCTAssertNil(AdaptiveLayout.fold(in: screen.view))

        window.hingePosture = .halfOpen
        layOut()
        XCTAssertEqual(AdaptiveLayout.fold(in: navigation.view), AdaptiveFold(frame: fold))
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, fold.maxX - safeArea.left)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, 0)

        window.hingePosture = .open
        layOut()
        XCTAssertEqual(screen.additionalSafeAreaInsets.left, symmetric)
        XCTAssertEqual(screen.additionalSafeAreaInsets.right, symmetric)
    }

    func testSettingsAndWalletPanesMeetAtTheFold() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Custom traits need iOS 17") }
        let fold = bookFold
        let profile = ProfileViewController(
            presenter: IPadProfilePresenterSpy(), iconGenerating: UniversalIconGenerator(),
            localizationManager: LocalizationManager.shared
        )
        try withHalfOpenWindow(root: profile, fold: fold) {
            profile.didReceive(state: .loaded(IPadProfileFixture.model()))
            profile.rootView.layoutIfNeeded()
            XCTAssertTrue(profile.rootView.usesColumns)
            XCTAssertLessThanOrEqual(profile.rootView.tableView.frame.maxX, fold.minX)
            XCTAssertGreaterThanOrEqual(profile.rootView.secondaryTableView.frame.minX, fold.maxX)
            XCTAssertGreaterThan(profile.rootView.tableView.frame.width, 400)
        }

        let wallet = FullWidthWalletHost()
        let layout = WalletMainContainerViewLayout(frame: .zero)
        wallet.view = layout
        try withHalfOpenWindow(root: wallet, fold: fold) {
            let header = layout.headerScrollView.convert(layout.headerScrollView.bounds, to: layout)
            let list = layout.pageViewControllerContainer.convert(layout.pageViewControllerContainer.bounds, to: layout)
            XCTAssertEqual(header.maxX, fold.minX, accuracy: 0.5)
            XCTAssertEqual(list.minX, fold.maxX, accuracy: 0.5)
        }
    }

    private func withHalfOpenWindow(root: UIViewController, fold: CGRect, check: () throws -> Void) throws {
        let window = try FearlessWindow(windowScene: liveWindowScene())
        window.rootViewController = root
        window.useSimulatedHinge()
        window.divisionRegions = { view in
            [AdaptiveFoldRegion(frame: window.convert(fold, to: view), isActive: true)]
        }
        window.hingePosture = .halfOpen
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        window.setNeedsLayout()
        window.layoutIfNeeded()
        root.view.frame = window.bounds
        root.view.setNeedsLayout()
        root.view.layoutIfNeeded()
        root.view.layoutIfNeeded()
        try check()
    }
}

private final class FullWidthWalletHost: UIViewController, AdaptiveFullWidthContent {}
