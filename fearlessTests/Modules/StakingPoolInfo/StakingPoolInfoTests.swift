import Foundation
import UIKit
import XCTest
@testable import fearless

final class StakingPoolInfoTests: XCTestCase {
    func testBindingUpdatesPoolAmountsCountsNamesAndRoleActions() {
        let view = StakingPoolInfoViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.bind(viewModel: model(root: true, changed: true))
        view.layoutIfNeeded()
        XCTAssertEqual(view.indexView.valueLabel.text, "7")
        XCTAssertEqual(view.nameView.valueLabel.text, "Pool")
        XCTAssertEqual(view.stateView.valueLabel.text, "Open")
        XCTAssertEqual(view.stakedView.valueTop.text, "100 DOT")
        XCTAssertEqual(view.stakedView.valueBottom.text, "$500")
        XCTAssertEqual(view.membersCountView.valueLabel.text, "12")
        XCTAssertEqual(view.validatorsView.valueLabel.attributedText?.string, "3")
        XCTAssertEqual(view.roleDepositorView.subtitle, "Depositor")
        XCTAssertEqual(view.roleRootView.subtitle, "Root")
        XCTAssertEqual(view.roleNominatorView.subtitle, "Nominator")
        XCTAssertEqual(view.roleBouncerView.subtitle, "Bouncer")
        XCTAssertFalse(view.saveRolesButton.isHidden)
        XCTAssertFalse(view.roleRootView.actionView.isHidden)
        XCTAssertGreaterThan(view.roleRootView.frame.height, 0)
        view.bind(viewModel: model(root: true, changed: false))
        XCTAssertTrue(view.saveRolesButton.isHidden)
    }

    func testStatusTransitionsShowCurrentEraAndClearMissingStatus() {
        let view = StakingPoolInfoViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(status: .active(era: 42))
        XCTAssertFalse(view.statusView.isHidden)
        XCTAssertTrue(view.statusView.valueView.detailsLabel.text?.contains("42") == true)
        view.bind(status: .inactive(era: 43))
        XCTAssertTrue(view.statusView.valueView.detailsLabel.text?.contains("43") == true)
        view.bind(status: .waiting(eraCountdown: nil, nominationEra: 43))
        XCTAssertEqual(view.statusView.valueView.detailsLabel.text, "")
        view.bind(status: nil)
        XCTAssertTrue(view.statusView.isHidden)
    }

    func testUnselectedValidatorsDoNotRetainAnOldEraLabel() {
        let view = StakingPoolInfoViewLayout()
        view.bind(status: .active(era: 42))
        view.bind(status: .validatorsNotSelected)
        XCTAssertFalse(view.statusView.isHidden)
        XCTAssertTrue(view.statusView.valueView.detailsLabel.text?.isEmpty ?? true)
    }

    func testUndefinedStatusHidesPreviouslyKnownStatus() {
        let view = StakingPoolInfoViewLayout()
        view.bind(status: .active(era: 42))
        view.bind(status: .undefined)
        XCTAssertTrue(view.statusView.isHidden)
    }

    func testRepeatedReadOnlyBindingHasOneCopyActionAndRootBindingRemovesOnlyCopying() {
        let view = StakingPoolInfoViewLayout()
        view.roleRootView.addTarget(view, action: #selector(UIView.setNeedsLayout), for: .touchUpInside)
        view.bind(viewModel: model(root: false))
        XCTAssertEqual(touchHandlers(view.roleRootView), 2)
        view.bind(viewModel: model(root: false))
        XCTAssertEqual(touchHandlers(view.roleRootView), 2)
        view.bind(viewModel: model(root: true))
        XCTAssertEqual(touchHandlers(view.roleRootView), 1)
        XCTAssertEqual(view.roleRootView.actionView.image, R.image.iconExpandable())
    }

    private func touchHandlers(_ control: UIControl) -> Int {
        var count = 0
        control.enumerateEventHandlers { _, _, events, _ in
            if events.contains(.touchUpInside) { count += 1 }
        }
        return count
    }

    private func model(root: Bool, changed: Bool = false) -> StakingPoolInfoViewModel {
        StakingPoolInfoViewModel(
            indexTitle: "7",
            name: "Pool",
            state: "Open",
            stakedAmountViewModel: BalanceViewModel(amount: "100 DOT", price: "$500"),
            membersCountTitle: "12",
            validatorsCountAttributedString: NSAttributedString(string: "3"),
            depositorName: "Depositor",
            rootName: "Root",
            nominatorName: "Nominator",
            bouncerName: "Bouncer",
            rolesChanged: changed,
            userIsRoot: root
        )
    }
}
