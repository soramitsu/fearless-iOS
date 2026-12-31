@testable import fearless
import Foundation
import XCTest

@MainActor
final class WalletMainAlertTests: XCTestCase {
    func testControllerWarningPreservesChainNameAndWaitsForUserAction() throws {
        let f = try WalletMainContractFixture()
        let issue = makeIssue()
        f.presenter.didReceiveControllerAccountIssue(issue: issue, hasStashItem: true)
        let alert = try XCTUnwrap(f.router.alerts.first)
        XCTAssertTrue(alert.0?.contains(issue.chainAsset.chain.name) == true)
        XCTAssertTrue(alert.3 === f.view)
        XCTAssertEqual(alert.2.count, 1)
        XCTAssertFalse(alert.2[0].title.isEmpty)
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testControllerWarningActionUsesExactIssueWalletAndAsset() async throws {
        let f = try WalletMainContractFixture()
        let issue = makeIssue()
        let routed = expectation(description: "Delayed controller route")
        f.router.onRoute = { name in XCTAssertEqual(name, "controller"); routed.fulfill() }
        f.presenter.didReceiveControllerAccountIssue(issue: issue, hasStashItem: true)
        try XCTUnwrap(f.router.alerts.first?.2.first?.handler)()
        await fulfillment(of: [routed], timeout: 3)
        XCTAssertEqual(f.router.routes.count, 1)
        XCTAssertEqual(f.router.routes.first?.wallet, issue.wallet)
        XCTAssertEqual(f.router.controllerAssets.first?.identifier, issue.chainAsset.identifier)
        XCTAssertTrue(f.router.routes.first?.view === f.view)
    }

    func testControllerWarningWithoutStashRoutesToMainStaking() async throws {
        let f = try WalletMainContractFixture()
        let routed = expectation(description: "Delayed staking route")
        f.router.onRoute = { name in XCTAssertEqual(name, "staking"); routed.fulfill() }
        f.presenter.didReceiveControllerAccountIssue(issue: makeIssue(), hasStashItem: false)
        try XCTUnwrap(f.router.alerts.first?.2.first?.handler)()
        await fulfillment(of: [routed], timeout: 3)
        XCTAssertEqual(f.router.routes.count, 1)
        XCTAssertTrue(f.router.controllerAssets.isEmpty)
        XCTAssertTrue(f.router.routes.first?.view === f.view)
    }

    func testDelayedControllerActionCannotRouteThroughReplacementScreen() async throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveControllerAccountIssue(issue: makeIssue(), hasStashItem: true)
        try XCTUnwrap(f.router.alerts.first?.2.first?.handler)()
        let replacement = WalletMainViewProbe()
        f.presenter.didLoad(view: replacement)
        let delayElapsed = expectation(description: "Original one-second route deadline elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { delayElapsed.fulfill() }
        await fulfillment(of: [delayElapsed], timeout: 3)
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    private func makeIssue() -> ControllerAccountIssue {
        ControllerAccountIssue(
            chainAsset: SendPresenterFixture.chainAsset(chainId: "synthetic-controller-network", symbol: "UNIT", precision: 2),
            wallet: WalletMainContractFixture.wallet(id: "synthetic-issue-wallet"), address: "synthetic-controller-address"
        )
    }
}
