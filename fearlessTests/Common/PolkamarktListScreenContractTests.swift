import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktListScreenContractTests: XCTestCase {
    func testListLabelsExplainNetworkCollateralAndFees() throws {
        let fixture = try PolkamarktListScreenFixture()
        XCTAssertEqual(fixture.controller.title, "Polkamarkt")
        let header = try XCTUnwrap(fixture.table.tableHeaderView as? UILabel)
        XCTAssertTrue(header.text?.contains("SORA") == true)
        XCTAssertTrue(header.text?.contains("KUSD collateral") == true)
        XCTAssertTrue(header.text?.contains("XOR network fees") == true)
    }

    func testOpenAndFinalizedRemainSeparateSections() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        XCTAssertEqual(fixture.controller.numberOfSections(in: fixture.table), 2)
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 1), 1)
        XCTAssertEqual(try fixture.cell(1).text, "Final question")
    }

    func testCloseBlockBoundaryMovesMarketToFinalized() async throws {
        let value = PolkamarktListScreenFixture.entry("17", "Closing question", "Governance", close: "0")
        let fixture = try PolkamarktListScreenFixture(entries: [value]); try await fixture.waitForLoaded()
        XCTAssertEqual(try fixture.cell().text, "No active markets")
        XCTAssertEqual(try fixture.cell(1).text, "Closing question")
    }

    func testCancelledMarketRemainsDiscoverable() async throws {
        let value = PolkamarktListScreenFixture.entry("17", "Cancelled question", "Other", status: "Cancelled")
        let fixture = try PolkamarktListScreenFixture(entries: [value]); try await fixture.waitForLoaded()
        XCTAssertEqual(try fixture.cell(1).text, "Cancelled question")
    }

    func testMissingRuntimeProbabilityIsNotInvented() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · Probability unavailable · KUSD")
    }

    func testSearchFindsCaseInsensitiveTitle() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("ALPHA")
        XCTAssertEqual(try fixture.cell().text, "Alpha governance")
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 0), 1)
    }

    func testSearchFindsCategory() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("sports")
        XCTAssertEqual(try fixture.cell().text, "Beta sports")
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 1), 0)
    }

    func testSearchFindsExactMarketId() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("18")
        XCTAssertEqual(try fixture.cell().text, "Beta sports")
    }

    func testSearchTrimsSurroundingWhitespace() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("  Alpha \n")
        XCTAssertEqual(try fixture.cell().text, "Alpha governance")
    }

    func testSearchAlsoAppliesToFinalizedMarkets() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("Final")
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 1), 1)
        XCTAssertEqual(try fixture.cell(1).text, "Final question")
    }

    func testClearingSearchRestoresCatalog() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("Sports"); try fixture.search(nil)
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 1), 1)
    }

    func testEmptyRuntimeCatalogHasExplicitEmptyRow() async throws {
        let fixture = try PolkamarktListScreenFixture(entries: []); try await fixture.waitForLoaded()
        XCTAssertEqual(try fixture.cell().text, "No active markets")
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 1), 0)
    }

    func testEmptyRowCannotNavigateToAMarket() async throws {
        let fixture = try PolkamarktListScreenFixture(entries: []); try await fixture.waitForLoaded()
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
        let cell = fixture.controller.tableView(fixture.table, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(cell.selectionStyle, .none)
        XCTAssertEqual(cell.accessoryType, .none)
    }

    func testSelectingFilteredMarketOpensTheMatchingIdentifier() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        try fixture.search("18")
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        let detail = try XCTUnwrap(fixture.navigation.topViewController as? PolkamarktMarketDetailViewController)
        detail.loadViewIfNeeded(); XCTAssertEqual(detail.title, "Market #18")
    }

    func testSelectingFinalizedMarketStillShowsItsDetails() async throws {
        let fixture = try PolkamarktListScreenFixture(); try await fixture.waitForLoaded()
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 1))
        let detail = try XCTUnwrap(fixture.navigation.topViewController as? PolkamarktMarketDetailViewController)
        detail.loadViewIfNeeded(); XCTAssertEqual(detail.title, "Market #19")
    }

    func testInitialDeepLinkSelectsMatchingClosedMarket() async throws {
        let fixture = try PolkamarktListScreenFixture(initial: "19"); try await fixture.waitForLoaded()
        let detail = try XCTUnwrap(fixture.navigation.topViewController as? PolkamarktMarketDetailViewController)
        detail.loadViewIfNeeded(); XCTAssertEqual(detail.title, "Market #19")
    }

    func testUnknownInitialMarketLeavesCatalogVisible() async throws {
        let fixture = try PolkamarktListScreenFixture(initial: "999"); try await fixture.waitForLoaded()
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }

    func testSearchChangesDoNotRepeatInitialDeepLinkNavigation() async throws {
        let fixture = try PolkamarktListScreenFixture(initial: "17"); try await fixture.waitForLoaded()
        fixture.navigation.popViewController(animated: false)
        try fixture.search("Sports"); try fixture.search(nil)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
    }

    func testListProbabilityZero() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "0")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · YES 0% · KUSD")
    }

    func testListProbabilityOne() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "1")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · YES 100% · KUSD")
    }

    func testListProbabilityFraction() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "0.25")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · YES 25% · KUSD")
    }

    func testListProbabilityTrailingText() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "0.5junk")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · Probability unavailable · KUSD")
    }

    func testListProbabilityInvalid() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "invalid")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · Probability unavailable · KUSD")
    }

    func testListProbabilityNegative() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "-0.1")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · Probability unavailable · KUSD")
    }

    func testListProbabilityOverOne() async throws {
        let fixture = try PolkamarktListScreenFixture(indexedProbability: "1.2")
        try await fixture.waitForLoaded(); try fixture.search("17")
        XCTAssertEqual(try fixture.cell().secondaryText, "#17 · Governance · Probability unavailable · KUSD")
    }
}
