@testable import fearless
import UIKit
import XCTest

@MainActor
final class DemeterDetailScreenTests: XCTestCase {
    override func tearDown() {
        ExactAssetPriceCache.shared.clear()
        super.tearDown()
    }

    func testFarmTitleUsesTheRuntimeCurrencySymbol() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        let controller = fixture.controller()
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.title, "Farm POOL")
    }

    func testStakeTitleUsesThePoolSymbol() {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller(farm: false)
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.title, "Stake POOL")
    }

    func testPoolPositionAndActionSectionsExposeTheirRows() {
        let controller = DemeterDisplayFixture().controller()
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.numberOfSections(in: controller.tableView), 3)
        for (section, count) in [4, 2, 3].enumerated() {
            XCTAssertEqual(controller.tableView(controller.tableView, numberOfRowsInSection: section), count)
        }
        for (section, title) in ["Pool", "Your position", "Actions"].enumerated() {
            XCTAssertEqual(
                controller.tableView(controller.tableView, titleForHeaderInSection: section),
                title
            )
        }
    }

    func testPoolRowsShowProtocolRewardAPRAndTVL() throws {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller()
        controller.loadViewIfNeeded()
        let expected = [
            ("Protocol", "SORA · Demeter Farming · XOR network fees"),
            ("Rewards", "REWARD"), ("APR", "7884%"), ("TVL", "$200")
        ]
        for (row, pair) in expected.enumerated() {
            let content = try fixture.content(controller, section: 0, row: row)
            XCTAssertEqual(content.text, pair.0)
            XCTAssertEqual(content.secondaryText, pair.1)
        }
    }

    func testPositionRowsUseIndependentPoolAndRewardPrecision() throws {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        let controller = fixture.controller()
        controller.loadViewIfNeeded()
        XCTAssertEqual(try fixture.content(controller, section: 1, row: 0).secondaryText, "1.25 POOL")
        XCTAssertEqual(try fixture.content(controller, section: 1, row: 1).secondaryText, "2.5 REWARD")
    }

    func testMissingPositionShowsZeroAmounts() throws {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller(position: false)
        controller.loadViewIfNeeded()
        XCTAssertEqual(try fixture.content(controller, section: 1, row: 0).secondaryText, "0 POOL")
        XCTAssertEqual(try fixture.content(controller, section: 1, row: 1).secondaryText, "0 REWARD")
    }

    func testRemovedPoolMarksDepositUnavailable() throws {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller(removed: true)
        controller.loadViewIfNeeded()
        let index = IndexPath(row: 0, section: 2)
        let cell = controller.tableView(controller.tableView, cellForRowAt: index)
        let content = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(content.text, "Deposit")
        XCTAssertEqual(content.secondaryText, "This pool is closed to new deposits.")
        XCTAssertEqual(cell.selectionStyle, .none)
        XCTAssertEqual(cell.accessoryType, .none)
    }

    func testRemovedPoolKeepsWithdrawAndClaimRowsAvailable() throws {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller(removed: true)
        controller.loadViewIfNeeded()
        for row in [1, 2] {
            let cell = controller.tableView(
                controller.tableView,
                cellForRowAt: IndexPath(row: row, section: 2)
            )
            XCTAssertEqual(cell.selectionStyle, .default)
            XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
        }
    }

    func testReadOnlyRuntimeShowsItsUnavailableReason() throws {
        let fixture = DemeterDisplayFixture()
        let controller = fixture.controller(readOnly: true)
        controller.loadViewIfNeeded()
        XCTAssertEqual(
            try fixture.content(controller, section: 2, row: 0).secondaryText,
            "Pool discovery is available, but this runtime cannot deposit, withdraw, or claim."
        )
    }

    func testSelectingInformationalRowsDoesNotOpenAnAction() {
        let controller = DemeterDisplayFixture().controller()
        controller.loadViewIfNeeded()
        controller.tableView(controller.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        controller.tableView(controller.tableView, didSelectRowAt: IndexPath(row: 1, section: 1))
        XCTAssertNil(controller.presentedViewController)
    }
}
