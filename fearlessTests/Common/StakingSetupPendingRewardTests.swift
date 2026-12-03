@testable import fearless
import SoraFoundation
import UIKit
import XCTest

final class StakingSetupPendingRewardTests: XCTestCase {

    func testRepeatedPayoutBindingKeepsOneContainerWidthConstraint() throws {
        let fixture = try StakingSetupScreenFixture()
        for _ in 0 ..< 4 {
            fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        }
        let container = try XCTUnwrap(fixture.stack.arrangedSubviews.last { child in
            fixture.labels(child).contains("account-en")
        })
        let widths = fixture.stack.constraints.filter {
            ($0.firstItem as? UIView) === container && $0.firstAttribute == .width &&
                ($0.secondItem as? UIView) === fixture.stack && $0.secondAttribute == .width
        }
        XCTAssertEqual(widths.count, 1)
    }
}
