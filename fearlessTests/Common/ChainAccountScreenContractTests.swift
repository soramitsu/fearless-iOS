import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ChainAccountScreenContractTests: XCTestCase {
    func testLoadingViewConnectsPresenterExactlyOnce() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.loadViewIfNeeded()
        XCTAssertEqual(fixture.presenter.events, ["setup"])
    }

    func testEmbeddedBalanceReceivesDidMoveToTheActualParent() throws {
        let fixture = try ChainAccountScreenFixture()
        XCTAssertTrue(fixture.child.parent === fixture.controller)
        XCTAssertTrue(fixture.child.moves.last === fixture.controller)
        XCTAssertTrue(fixture.child.view.superview === fixture.controller.rootView.walletBalanceViewContainer)
    }

    func testEveryVisibleControlForwardsItsOwnAction() throws {
        let fixture = try ChainAccountScreenFixture()
        let view = fixture.controller.rootView
        fixture.controller.didReceiveState(.loaded(fixture.model()))
        [view.backButton, view.optionsButton, view.sendButton, view.receiveButton,
         view.buyButton, view.crossChainButton, view.selectNetworkButton, view.polkaswapButton,
         view.infoButton].forEach { $0.sendActions(for: .touchUpInside) }
        XCTAssertEqual(
            fixture.presenter.events,
            ["setup", "back", "options", "send", "receive", "buy", "crossChain", "selectNetwork", "swap", "locked"]
        )
    }

    func testCopyCompletionForwardsStatusAction() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.rootView.addressCopyableLabel.onСopied?()
        XCTAssertEqual(fixture.presenter.events, ["setup", "copied"])
    }

    func testReloadForwardsPullToRefresh() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.reload()
        XCTAssertEqual(fixture.presenter.events, ["setup", "refresh"])
    }

    func testSimpleModeHidesActionsOptionsAndAddress() throws {
        let fixture = try ChainAccountScreenFixture(mode: .simple)
        fixture.controller.didReceiveState(.loaded(fixture.model(mode: .simple)))
        XCTAssertTrue(fixture.controller.rootView.actionsView.isHidden)
        XCTAssertTrue(fixture.controller.rootView.optionsButton.isHidden)
        XCTAssertTrue(fixture.controller.rootView.addressCopyableLabel.isHidden)
        XCTAssertEqual(fixture.controller.preferredContentHeight, 100)
    }

    func testExtendedModeShowsActionsAndCurrentAddress() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceiveState(.loaded(fixture.model()))
        XCTAssertFalse(fixture.controller.rootView.actionsView.isHidden)
        XCTAssertFalse(fixture.controller.rootView.optionsButton.isHidden)
        XCTAssertFalse(fixture.controller.rootView.addressCopyableLabel.isHidden)
        XCTAssertGreaterThan(fixture.controller.preferredContentHeight, 100)
    }

    func testMissingAddressHidesPreviousAddress() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceiveState(.loaded(fixture.model()))
        fixture.controller.didReceiveState(.loaded(fixture.model(address: nil)))
        XCTAssertTrue(fixture.controller.rootView.addressCopyableLabel.isHidden)
    }

    func testActionAvailabilityChangesAreReflectedOnRebind() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceiveState(.loaded(fixture.model()))
        fixture.controller.didReceiveState(.loaded(fixture.model(actions: false)))
        let root = fixture.controller.rootView
        XCTAssertTrue(root.sendButton.isHidden)
        XCTAssertTrue(root.buyButton.isHidden)
        XCTAssertTrue(root.polkaswapButton.isHidden)
        XCTAssertTrue(root.crossChainButton.isHidden)
        XCTAssertTrue(root.optionsButton.isHidden)
        fixture.controller.didReceiveState(.loaded(fixture.model()))
        XCTAssertFalse(root.sendButton.isHidden)
        XCTAssertFalse(root.buyButton.isHidden)
        XCTAssertFalse(root.polkaswapButton.isHidden)
        XCTAssertFalse(root.crossChainButton.isHidden)
    }

    func testLockedBalanceShowsInfoAndExactValues() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceive(balanceViewModel: fixture.balance(locked: true))
        XCTAssertEqual(fixture.controller.rootView.transferableBalanceView.valueTop.text, "12.34")
        XCTAssertEqual(fixture.controller.rootView.balanceLocksView.valueTop.text, "5.6")
        XCTAssertFalse(fixture.controller.rootView.infoButton.isHidden)
    }

    func testNoLockedBalanceHidesPriorInfoAction() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceive(balanceViewModel: fixture.balance(locked: true))
        fixture.controller.didReceive(balanceViewModel: fixture.balance(locked: false))
        XCTAssertTrue(fixture.controller.rootView.infoButton.isHidden)
    }

    func testUnknownBalanceHidesPriorLockedInfoAction() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.didReceive(balanceViewModel: fixture.balance(locked: true))
        fixture.controller.didReceive(balanceViewModel: nil)
        XCTAssertTrue(fixture.controller.rootView.infoButton.isHidden)
    }

    func testLocaleRebindUpdatesActionTitles() throws {
        let fixture = try ChainAccountScreenFixture()
        fixture.controller.rootView.locale = Locale(identifier: "en")
        let english = fixture.controller.rootView.sendButton.title(for: .normal)
        fixture.controller.rootView.locale = Locale(identifier: "ja")
        XCTAssertNotEqual(english, fixture.controller.rootView.sendButton.title(for: .normal))
        XCTAssertNotNil(fixture.controller.rootView.sendButton.title(for: .normal))
    }

    func testSimpleNetworkLabelUpdatesWhenLocaleChanges() throws {
        let fixture = try ChainAccountScreenFixture(mode: .simple)
        fixture.controller.rootView.locale = Locale(identifier: "en")
        fixture.controller.didReceiveState(.loaded(fixture.model(mode: .simple)))
        let initial = fixture.labels(fixture.controller.rootView.selectNetworkButton)
        fixture.controller.rootView.locale = Locale(identifier: "ja")
        XCTAssertNotEqual(initial, fixture.labels(fixture.controller.rootView.selectNetworkButton))
    }
}

@MainActor
final class ChainAccountScreenFixture {
    let presenter = ChainAccountScreenPresenter()
    let child = ChainAccountBalanceChild()
    let controller: ChainAccountViewController
    init(mode: ChainAccountViewMode = .extended) throws {
        controller = ChainAccountViewController(
            presenter: presenter,
            balanceInfoViewController: child,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            mode: mode
        )
        controller.loadViewIfNeeded()
    }

    func model(
        mode: ChainAccountViewMode = .extended,
        address: String? = "address-123",
        actions: Bool = true
    ) -> ChainAccountViewModel {
        ChainAccountViewModel(
            walletName: "Wallet",
            selectedChainName: "Network",
            selectedChainIcon: nil,
            address: address,
            assetModel: nil,
            sendButtonVisible: actions,
            buyButtonVisible: actions,
            polkaswapButtonVisible: actions,
            xcmButtomVisible: actions,
            optionsButtonVisible: actions,
            mode: mode
        )
    }

    func balance(locked: Bool) -> ChainAccountBalanceViewModel {
        ChainAccountBalanceViewModel(
            transferrableValue: LocalizableResource { _ in BalanceViewModel(amount: "12.34", price: "$24.68") },
            lockedValue: LocalizableResource { _ in BalanceViewModel(amount: "5.6", price: "$11.2") },
            hasLockedTokens: locked
        )
    }

    func labels(_ root: UIView) -> [String] {
        (root as? UILabel).map { [$0.text ?? ""] } ?? root.subviews.flatMap { labels($0) }
    }
}

final class ChainAccountScreenPresenter: ChainAccountPresenterProtocol {
    var events: [String] = []
    func setup() { events.append("setup") }
    func didTapBackButton() { events.append("back") }
    func didTapSendButton() { events.append("send") }
    func didTapReceiveButton() { events.append("receive") }
    func didTapBuyButton() { events.append("buy") }
    func didTapOptionsButton() { events.append("options") }
    func didTapCrossChainButton() { events.append("crossChain") }
    func didTapSelectNetwork() { events.append("selectNetwork") }
    func addressDidCopied() { events.append("copied") }
    func didTapPolkaswapButton() { events.append("swap") }
    func didTapLockedInfoButton() { events.append("locked") }
    func didPullToRefresh() { events.append("refresh") }
}

final class ChainAccountBalanceChild: UIViewController {
    var moves: [UIViewController] = []
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if let parent { moves.append(parent) }
    }
}
