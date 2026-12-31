import UIKit
import XCTest
@testable import fearless

@MainActor
struct HistoryContainerFixture {
    let pane: HistoryPaneFixture
    let accountOutput: HistoryAccountOutput
    let account: ChainAccountViewController
    let balance: UIViewController
    let container: ContainerViewController

    init() throws {
        pane = try HistoryPaneFixture()
        accountOutput = HistoryAccountOutput()
        balance = UIViewController()
        account = ChainAccountViewController(
            presenter: accountOutput,
            balanceInfoViewController: balance,
            localizationManager: pane.locale,
            mode: .simple
        )
        container = ContainerViewController()
        container.content = account
        container.draggable = pane.view
        container.loadViewIfNeeded()
        container.view.frame = UIScreen.main.bounds
        layout()
    }

    func layout() {
        container.view.setNeedsLayout()
        container.view.layoutIfNeeded()
        pane.layout()
    }

    var shadows: [UIView] {
        container.scrollView.subviews.filter {
            type(of: $0) == UIView.self && $0.backgroundColor == .black &&
                $0 !== account.view && $0 !== pane.view.view
        }
    }
}

final class HistoryAccountOutput: ChainAccountPresenterProtocol {
    private(set) var refreshes = 0
    private(set) var setups = 0

    func setup() { setups += 1 }
    func didPullToRefresh() { refreshes += 1 }
    func didTapBackButton() {}
    func didTapSendButton() {}
    func didTapReceiveButton() {}
    func didTapBuyButton() {}
    func didTapOptionsButton() {}
    func didTapCrossChainButton() {}
    func didTapSelectNetwork() {}
    func addressDidCopied() {}
    func didTapPolkaswapButton() {}
    func didTapLockedInfoButton() {}
}
