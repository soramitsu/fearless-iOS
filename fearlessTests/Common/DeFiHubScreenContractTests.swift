import UIKit
import XCTest
@testable import fearless

@MainActor
final class DeFiHubScreenContractTests: XCTestCase {
    private func subject(_ source: DeFiPositionSourceLoading? = nil) -> DeFiHubViewController {
        let aggregator = DeFiPositionsAggregator(
            sources: source.map { [$0] } ?? [],
            explicitlyUnavailableRows: []
        )
        let controller = DeFiHubViewController(
            wallet: AccountGenerator.generateMetaAccount(),
            positionsAggregator: aggregator
        )
        controller.loadViewIfNeeded()
        return controller
    }

    private func table(_ controller: DeFiHubViewController) throws -> UITableView {
        try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
    }

    private func configuration(
        _ controller: DeFiHubViewController, row: Int, section: Int = 0
    ) throws -> UIListContentConfiguration {
        let table = try table(controller)
        let cell = controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
        return try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    private func waitForTitle(_ title: String, controller: DeFiHubViewController) async {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { [weak controller] _, _ in
            guard let controller else { return false }
            return (try? self.configuration(controller, row: 0).text) == title
        }, object: nil)
        await fulfillment(of: [visible], timeout: 2)
    }

    func testLoadDisplaysPositionLoadingBeforeAnyRequest() throws {
        let controller = subject(); let table = try table(controller)
        XCTAssertEqual(controller.numberOfSections(in: table), 2)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(try configuration(controller, row: 0).text, "Loading positions…")
        XCTAssertNotNil(try configuration(controller, row: 0).image)
    }

    func testEveryOpportunityHasNameIconAndDescription() throws {
        let controller = subject(); let table = try table(controller)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 1), 5)
        let names = ["Staking", "Nomination pools", "Liquidity pools", "Farming", "Polkamarkt"]
        for (row, name) in names.enumerated() {
            let config = try configuration(controller, row: row, section: 1)
            XCTAssertEqual(config.text, name); XCTAssertNotNil(config.image)
            XCTAssertFalse(config.secondaryText?.isEmpty ?? true)
            XCTAssertEqual(config.textProperties.numberOfLines, 0)
            XCTAssertEqual(config.secondaryTextProperties.numberOfLines, 0)
        }
    }

    func testHeadersAndRefreshAccessibilityArePresent() throws {
        let controller = subject(); let table = try table(controller)
        XCTAssertEqual(controller.tableView(table, titleForHeaderInSection: 0), "Your positions")
        XCTAssertEqual(
            controller.tableView(table, titleForHeaderInSection: 1),
            NSLocalizedString("ux.explore_earn", value: "Explore ways to earn", comment: "")
        )
        XCTAssertNil(controller.tableView(table, titleForHeaderInSection: 3))
        XCTAssertEqual(
            controller.navigationItem.rightBarButtonItem?.accessibilityLabel,
            NSLocalizedString("ux.refresh_positions", value: "Refresh positions", comment: "")
        )
    }

    func testSuccessfulEmptyLoadRendersHonestEmptyState() async throws {
        let controller = subject(); controller.viewWillAppear(false)
        let title = NSLocalizedString(
            "ux.positions_empty",
            value: "You have no active positions",
            comment: ""
        )
        await waitForTitle(title, controller: controller)
        XCTAssertEqual(
            try configuration(controller, row: 0).secondaryText,
            NSLocalizedString(
                "ux.positions_explore",
                value: "Explore ways to earn below.",
                comment: ""
            )
        )
        let cell = controller.tableView(try table(controller), cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(cell.selectionStyle, .none); XCTAssertEqual(cell.accessoryType, .none)
    }

    func testLoadedPositionPreservesExactBalanceDescription() async throws {
        let row = DeFiSourceProbe.row("owned", title: "Owned position")
        let controller = subject(DeFiSourceProbe(responses: [.success([row])]))
        controller.viewWillAppear(false); await waitForTitle(row.title, controller: controller)
        XCTAssertEqual(try configuration(controller, row: 0).secondaryText, row.subtitle)
        XCTAssertNotNil(try configuration(controller, row: 0).image)
    }

    func testFailedLoadRendersUnavailableRatherThanEmpty() async throws {
        let controller = subject(DeFiSourceProbe(responses: [.failure(DeFiProbeError.offline)]))
        controller
            .viewWillAppear(false); await waitForTitle("Farm positions unavailable", controller: controller)
        XCTAssertEqual(
            try configuration(controller, row: 0).secondaryText,
            NSLocalizedString(
                "ux.positions_unavailable",
                value: "These positions could not be loaded. Try again.",
                comment: ""
            )
        )
    }

    func testSecondAppearanceCanRecoverFromFailure() async throws {
        let row = DeFiSourceProbe.row("recovered")
        let controller =
            subject(DeFiSourceProbe(responses: [.failure(DeFiProbeError.offline), .success([row])]))
        controller
            .viewWillAppear(false); await waitForTitle("Farm positions unavailable", controller: controller)
        controller.viewWillAppear(false); await waitForTitle(row.title, controller: controller)
        XCTAssertEqual(controller.tableView(try table(controller), numberOfRowsInSection: 0), 1)
    }

    func testLateOldRefreshCannotReplaceCurrentVisiblePosition() async throws {
        let entered = expectation(description: "old request"); let gate = DeFiResponseGate()
        let current = DeFiSourceProbe.row("current")
        let source = DeFiSourceProbe(
            responses: [.success([.init(
                id: "old",
                feature: .staking,
                kind: .position,
                title: "old",
                subtitle: "old"
            )]), .success([current])],
            gates: [gate],
            callbacks: [{ entered.fulfill() }]
        )
        let controller = subject(source); controller.viewWillAppear(false)
        await fulfillment(of: [entered], timeout: 2)
        controller.viewWillAppear(false); await waitForTitle("current", controller: controller)
        await gate.release()
        for _ in 0 ..< 10 { await Task.yield() }
        XCTAssertEqual(try configuration(controller, row: 0).text, "current")
    }

    func testPendingRequestDoesNotKeepClosedControllerAlive() async throws {
        let entered = expectation(description: "source held"); let gate = DeFiResponseGate()
        let source = DeFiSourceProbe(
            responses: [.success([])],
            gates: [gate],
            callbacks: [{ entered.fulfill() }]
        )
        var controller: DeFiHubViewController? = subject(source)
        weak var weakController = controller
        controller?.viewWillAppear(false); await fulfillment(of: [entered], timeout: 2)
        controller = nil
        XCTAssertNil(weakController)
        await gate.release()
    }

    func testSelectingLoadingPositionDoesNotNavigate() throws {
        let controller = subject(); let navigation = UINavigationController(rootViewController: controller)
        controller.tableView(try table(controller), didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(navigation.viewControllers.count, 1)
        XCTAssertNil(controller.presentedViewController)
    }
}
