import XCTest
import UIKit
import SoraFoundation
import SoraKeystore
import SSFModels
@testable import fearless

final class CovHWMCViewOutputSpy: WalletMainContainerViewOutput {
    private(set) var calls: [String] = []
    private(set) var homeActions: [WalletHomeAction] = []

    func didLoad(view _: WalletMainContainerViewInput) { calls.append("load") }
    func didTapOnSwitchWallet() { calls.append("switch") }
    func didTapOnQR() { calls.append("qr") }
    func didTapSearch() { calls.append("search") }
    func didTapSelectNetwork() { calls.append("network") }
    func didTapOnBalance() { calls.append("balance") }
    func addressDidCopied() { calls.append("copied") }
    func didTapHomeAction(_ action: WalletHomeAction) { homeActions.append(action) }
}

final class CovHWMCViewTests: XCTestCase {
    private var window: UIWindow?
    private let pages = [UIViewController(), UIViewController()]

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    private func makeController(
        networkActions: WalletNetworkStatusViewController.Actions? = nil
    ) throws -> (WalletMainContainerViewController, CovHWMCViewOutputSpy) {
        let output = CovHWMCViewOutputSpy()
        let controller = WalletMainContainerViewController(
            balanceInfoViewController: UIViewController(),
            pageControllers: pages,
            output: output,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            networkActions: networkActions
        )
        window = CovHAssetListFixture.host(controller)
        return (controller, output)
    }

    func testControlsReachTheOutput() throws {
        let (controller, output) = try makeController()
        let rootView = controller.rootView

        rootView.switchWalletButton.sendActions(for: .touchUpInside)
        rootView.scanQRButton.sendActions(for: .touchUpInside)
        rootView.searchButton.sendActions(for: .touchUpInside)
        rootView.selectNetworkButton.sendActions(for: .touchUpInside)
        controller.perform(NSSelectorFromString("handleBalanceDidTap"))
        [rootView.sendButton, rootView.receiveButton, rootView.buyButton, rootView.swapButton].forEach {
            $0.sendActions(for: .touchUpInside)
        }

        XCTAssertEqual(output.calls, ["load", "switch", "qr", "search", "network", "balance"])
        XCTAssertEqual(output.homeActions, [.send, .receive, .buy, .swap])
    }

    func testViewModelAndNftAvailabilityAreShown() throws {
        let (controller, _) = try makeController()
        let rootView = controller.rootView

        controller.didReceiveViewModel(WalletMainContainerViewModel(
            walletName: "Cov H wallet",
            selectedFilter: "All networks",
            selectedFilterImage: nil,
            address: "5Cov"
        ))
        XCTAssertEqual(rootView.switchWalletButton.accessibilityValue, "Cov H wallet")
        XCTAssertEqual(rootView.selectNetworkButton.accessibilityValue, "All networks")
        XCTAssertFalse(rootView.addressCopyableLabel.isHidden)

        controller.didReceiveViewModel(WalletMainContainerViewModel(
            walletName: "Cov H wallet",
            selectedFilter: "Popular",
            selectedFilterImage: nil,
            address: nil
        ))
        XCTAssertTrue(rootView.addressCopyableLabel.isHidden)

        controller.didReceiveNftAvailability(isNftAvailable: false)
        XCTAssertTrue(rootView.segmentContainer.isHidden)
        controller.didReceiveNftAvailability(isNftAvailable: true)
        XCTAssertFalse(rootView.segmentContainer.isHidden)
    }

    func testSyncUpdatesDriveTheSunBadge() throws {
        let (controller, _) = try makeController()
        let badge = controller.rootView.sunBadgeView

        controller.didReceive(syncUpdate: .catalogFailed)
        XCTAssertEqual(badge.syncState, .failed(unreachable: 0))

        controller.didReceive(syncUpdate: .catalog(running: true))
        XCTAssertEqual(badge.syncState, .syncing(progress: nil))

        controller.didReceive(syncUpdate: .catalog(running: false))
        controller.didReceive(syncUpdate: .connection(chainId: "cov-h", name: "Test network", .connected))
        XCTAssertEqual(badge.syncState, .synced)
    }

    func testTappingNetworkCountOpensLiveBreakdownAndDoesNotToggleBalance() throws {
        var retries: [String] = []
        var selections: [String] = []
        let picker = UIViewController()
        let (controller, output) = try makeController(networkActions: .init(
            retry: { retries.append($0) },
            nodePicker: { id in
                selections.append(id)
                return picker
            }
        ))
        let window = try XCTUnwrap(window)
        let row = controller.rootView.sunlit.syncDial
        row.sendActions(for: .touchUpInside)
        XCTAssertNil(controller.presentedViewController)

        for index in 1 ... 36 {
            let state: FWSyncTracker.Connection = index <= 32 ? .connected : .connecting
            controller.didReceive(syncUpdate: .connection(chainId: "id-\(index)", name: "Network \(index)", state))
        }
        controller.didReceive(syncUpdate: .connection(chainId: "id-34", name: "Network 34", .unreachable, canRetry: true))
        window.layoutIfNeeded()
        XCTAssertEqual(row.countLabel.text, "32 / 36")
        XCTAssertGreaterThanOrEqual(row.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(row.bounds.height, 44)
        for target in [row.countLabel, row.dial] as [UIView] {
            let center = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: window)
            XCTAssertTrue(window.hitTest(center, with: nil) === row)
        }

        row.sendActions(for: .touchUpInside)
        let navigation = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let status = try XCTUnwrap(navigation.topViewController as? WalletNetworkStatusViewController)
        CovHAssetListFixture.spin { status.viewIfLoaded?.window != nil && !navigation.isBeingPresented }
        XCTAssertNotNil(status.viewIfLoaded?.window)
        XCTAssertFalse(navigation.isBeingPresented)
        let table = try XCTUnwrap(status.tableView)
        XCTAssertEqual(status.title, "Network status")
        XCTAssertEqual(table.numberOfSections, 4)
        XCTAssertEqual((0 ..< 4).map { table.numberOfRows(inSection: $0) }, [1, 1, 3, 32])
        XCTAssertEqual(status.tableView(table, titleForHeaderInSection: 1), "Unreachable (1)")
        XCTAssertEqual(status.tableView(table, titleForHeaderInSection: 2), "Pending (3)")
        XCTAssertEqual(status.tableView(table, titleForHeaderInSection: 3), "Connected (32)")
        func content(_ section: Int, _ row: Int = 0) throws -> UIListContentConfiguration {
            let cell = status.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
            return try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
        }
        XCTAssertEqual(try content(0).text, "32 of 36 connected")
        XCTAssertNotNil(try content(0).secondaryText)
        XCTAssertEqual(try content(1).text, "Network 34")
        XCTAssertEqual(try content(2).text, "Network 33")
        XCTAssertEqual(try content(2, 2).text, "Network 36")
        XCTAssertEqual(try content(3, 1).text, "Network 2")
        let preview = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        preview.name = "Network status with sample connections"
        preview.lifetime = .keepAlways
        add(preview)

        let failedIndex = IndexPath(row: 0, section: 1)
        XCTAssertNil(status.tableView(table, willSelectRowAt: IndexPath(row: 0, section: 0)))
        XCTAssertEqual(status.tableView(table, willSelectRowAt: failedIndex), failedIndex)
        let failed = status.tableView(table, cellForRowAt: failedIndex)
        let retry = try XCTUnwrap(failed.accessoryView as? UIButton)
        XCTAssertNil(status.tableView(table, cellForRowAt: IndexPath(row: 0, section: 2)).accessoryView)
        XCTAssertGreaterThanOrEqual(retry.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(retry.bounds.width, 44)
        XCTAssertEqual(try content(1).secondaryText, "Switch node")
        retry.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(retries, ["id-34"])
        XCTAssertTrue(selections.isEmpty)
        XCTAssertTrue(WalletSyncUpdate.canRetry(.waitingReconnection(attempt: 1)))
        XCTAssertFalse(WalletSyncUpdate.canRetry(.connecting(attempt: 1)))
        XCTAssertFalse(WalletSyncUpdate.canRetry(.notReachable))
        XCTAssertFalse(WalletSyncUpdate.canRetry(.connected))
        status.tableView(table, didSelectRowAt: failedIndex)
        CovHAssetListFixture.spin { picker.viewIfLoaded?.window != nil && !picker.isBeingPresented }
        XCTAssertTrue(status.presentedViewController === picker)
        XCTAssertEqual(selections, ["id-34"])
        status.dismiss(animated: false)
        CovHAssetListFixture.spin { status.presentedViewController == nil }

        for index in 33 ... 36 {
            controller.didReceive(syncUpdate: .connection(chainId: "id-\(index)", name: "", .connected))
        }
        XCTAssertEqual(table.numberOfSections, 2)
        XCTAssertEqual(table.numberOfRows(inSection: 1), 36)
        XCTAssertEqual(try content(1, 33).text, "Network 34")
        XCTAssertEqual(try content(0).text, "36 of 36 connected")
        XCTAssertNil(try content(0).secondaryText)
        retry.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(retries, ["id-34"], "A stale control cannot retry a recovered network")
        let connected = status.tableView(table, cellForRowAt: failedIndex)
        XCTAssertNil(connected.accessoryView)
        XCTAssertEqual(connected.accessoryType, .disclosureIndicator)
        XCTAssertTrue(row.countLabel.isHidden)
        XCTAssertTrue(row.isEnabled)
        controller.didReceive(syncUpdate: .connections([
            "id-2": .init(name: "Renamed network", state: .connected),
            "id-3": .init(name: "Network 3", state: .connecting)
        ]))
        XCTAssertEqual(try content(0).text, "1 of 2 connected")
        XCTAssertEqual(try content(2).text, "Renamed network")
        XCTAssertEqual(row.countLabel.text, "1 / 2")
        controller.didReceive(syncUpdate: .connections([:]))
        XCTAssertTrue(controller.rootView.sunlit.syncTracker.connections.isEmpty)
        XCTAssertFalse(row.isEnabled)
        let done = try XCTUnwrap(status.navigationItem.rightBarButtonItem)
        let action = try XCTUnwrap(done.action)
        XCTAssertTrue(UIApplication.shared.sendAction(action, to: done.target, from: done, for: nil))
        CovHAssetListFixture.spin { controller.presentedViewController == nil }
        XCTAssertNil(controller.presentedViewController)
        XCTAssertEqual(output.calls, ["load"])
    }

    // FWShikibanDebugSeams exists only in DEBUG builds.
    #if DEBUG
        func testDebugSyncSeamPlaysSyntheticNetworks() throws {
            let (controller, _) = try makeController()
            let badge = controller.rootView.sunBadgeView

            NotificationCenter.default.post(name: FWShikibanDebugSeams.syncNotification, object: nil, userInfo: ["failures": 2])
            CovHAssetListFixture.spin { badge.syncState != .idle }
            guard case .syncing = badge.syncState else { return XCTFail("The synthetic networks start connecting") }

            CovHAssetListFixture.spin(timeout: 6) { badge.syncState == .failed(unreachable: 2) }
            XCTAssertEqual(badge.syncState, .failed(unreachable: 2))
        }
    #endif

    func testSegmentsSwitchPagesAndFlightTiersCoverTheScreen() throws {
        let (controller, _) = try makeController()
        let pageController = controller.rootView.pageViewController

        controller.didSelect(1)
        CovHAssetListFixture.spin { pageController.viewControllers?.first === self.pages[1] }
        XCTAssertTrue(pageController.viewControllers?.first === pages[1])

        controller.didSelect(0)
        CovHAssetListFixture.spin { pageController.viewControllers?.first === self.pages[0] }
        XCTAssertTrue(pageController.viewControllers?.first === pages[0])

        XCTAssertEqual(UIPageViewController.NavigationDirection(from: 0), .reverse)
        XCTAssertEqual(UIPageViewController.NavigationDirection(from: 1), .forward)
        XCTAssertNil(UIPageViewController.NavigationDirection(from: 2))

        let tiers = controller.flightTiers
        XCTAssertEqual(tiers.map(\.tier), [0, 1, 2, 4])
        XCTAssertTrue(tiers.last?.view === controller.rootView.flightTiers.last?.view)
    }

    func testViewModelFactoryNamesEveryFilter() throws {
        let factory = WalletMainContainerViewModelFactory()
        let wallet = AccountGenerator.generateMetaAccount()
        let locale = Locale(identifier: "en")
        let languages = locale.rLanguages
        let chain = CovHAssetListFixture.chain(name: "Cov H chain")
        let iconChain = ChainModel(
            rank: nil, disabled: false, chainId: "cov-h-icon", parentId: nil, paraId: nil, name: "Icon chain", xcm: nil,
            nodes: [], addressPrefix: 42, types: nil, icon: URL(string: "https://cov-h.invalid/icon.svg"), options: nil,
            externalApi: nil, selectedNode: nil, customNodes: nil, iosMinAppVersion: nil, identityChain: nil
        )

        let byChain = factory.buildViewModel(selectedFilter: .chain(iconChain.chainId), selectedChains: [chain, iconChain], selectedMetaAccount: wallet, locale: locale)
        XCTAssertEqual(byChain.selectedFilter, "Icon chain")
        XCTAssertNotNil(byChain.selectedFilterImage)
        XCTAssertEqual(byChain.walletName, wallet.name)

        let missing = factory.buildViewModel(selectedFilter: .chain("cov-h-missing"), selectedChains: [chain], selectedMetaAccount: wallet, locale: locale)
        XCTAssertEqual(missing.selectedFilter, "")
        XCTAssertNil(missing.selectedFilterImage)
        XCTAssertNil(missing.address)

        let all = factory.buildViewModel(selectedFilter: .all, selectedChains: [], selectedMetaAccount: wallet, locale: locale)
        XCTAssertEqual(all.selectedFilter, R.string.localizable.chainSelectionAllNetworks(preferredLanguages: languages))
        let popular = factory.buildViewModel(selectedFilter: .popular, selectedChains: [], selectedMetaAccount: wallet, locale: locale)
        XCTAssertEqual(popular.selectedFilter, R.string.localizable.networkManagementPopular(preferredLanguages: languages))
        let favourite = factory.buildViewModel(selectedFilter: .favourite, selectedChains: [], selectedMetaAccount: wallet, locale: locale)
        XCTAssertEqual(favourite.selectedFilter, R.string.localizable.networkManagmentFavourite(preferredLanguages: languages))
    }
}
