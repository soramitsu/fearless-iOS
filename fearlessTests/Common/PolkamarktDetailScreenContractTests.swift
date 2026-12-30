import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktDetailScreenContractTests: XCTestCase {
    func testTitleBindsExactMarketIdentifier() throws {
        XCTAssertEqual(try PolkamarktScreenFixture().controller.title, "Market #17")
    }

    func testAllDetailSectionsRemainAvailableWithoutTradingCapability() throws {
        let fixture = try PolkamarktScreenFixture()
        XCTAssertEqual(fixture.controller.numberOfSections(in: fixture.table), 5)
        XCTAssertEqual(
            (0 ..< 5).map { fixture.controller.tableView(fixture.table, numberOfRowsInSection: $0) },
            [1, 4, 1, 4, 2]
        )
    }

    func testSectionsHaveDistinctSemanticTitles() throws {
        let fixture = try PolkamarktScreenFixture()
        let titles = (0 ..< 5).compactMap { fixture.controller.tableView(fixture.table, titleForHeaderInSection: $0) }
        XCTAssertEqual(titles, [
            "Network and collateral", "Will the proposal pass?", "YES probability history", "Trade", "Claims"
        ])
    }

    func testUnknownSectionHasNoHeaderOrRows() throws {
        let fixture = try PolkamarktScreenFixture()
        XCTAssertNil(fixture.controller.tableView(fixture.table, titleForHeaderInSection: 99))
        XCTAssertEqual(fixture.controller.tableView(fixture.table, numberOfRowsInSection: 99), 0)
    }

    func testNetworkRowNamesCollateralAndFeeAssets() throws {
        XCTAssertEqual(try PolkamarktScreenFixture().cell(0).text, "SORA · KUSD collateral · XOR fees")
    }

    func testOpenMarketStatusBeforeBoundary() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(current: "99").cell(1).secondaryText, "Open")
    }

    func testCloseBlockBoundaryIsClosed() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(current: "100").cell(1).secondaryText, "Closed")
    }

    func testResolvedMarketStaysResolvedBeforeCloseBlock() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(status: "resolved").cell(1).secondaryText, "Resolved")
    }

    func testCancelledMarketStaysCancelledBeforeCloseBlock() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(status: "cancelled").cell(1).secondaryText, "Cancelled")
    }

    func testCategoryIsNotReplacedByDescription() throws {
        XCTAssertEqual(try PolkamarktScreenFixture().cell(1, 1).secondaryText, "Governance")
    }

    func testProbabilityFractionIsDisplayedAsPercentage() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(probability: "0.25").cell(1, 2).secondaryText, "25%")
    }

    func testMissingProbabilityIsUnavailable() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(probability: nil).cell(1, 2).secondaryText, "Unavailable")
    }

    func testMalformedProbabilityDoesNotInventZeroChance() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(probability: "invalid").cell(1, 2).secondaryText, "Unavailable")
    }

    func testNegativeProbabilityIsUnavailable() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(probability: "-0.1").cell(1, 2).secondaryText, "Unavailable")
    }

    func testProbabilityGreaterThanOneIsUnavailable() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(probability: "1.2").cell(1, 2).secondaryText, "Unavailable")
    }

    func testProbabilityWithTrailingTextIsUnavailable() throws {
        let fixture = try PolkamarktScreenFixture(probability: "0.5junk")
        XCTAssertEqual(try fixture.cell(1, 2).secondaryText, "Unavailable")
    }

    func testMaximumProbabilityWithTrailingTextIsUnavailable() throws {
        let fixture = try PolkamarktScreenFixture(probability: "1abc")
        XCTAssertEqual(try fixture.cell(1, 2).secondaryText, "Unavailable")
    }

    func testLiquidityUsdKeepsUsdUnit() throws {
        XCTAssertEqual(try PolkamarktScreenFixture(liquidity: "12.5").cell(1, 3).secondaryText, "12.5 USD")
    }

    func testAbsentHistoryShowsUnavailableInsteadOfZeroProbability() throws {
        let cell = try PolkamarktScreenFixture().cell(2)
        XCTAssertEqual(cell.text, "Probability history unavailable")
        XCTAssertTrue(cell.secondaryText?.contains("indexer") == true)
    }

    func testBuyAndSellRowsNameDirectionAndOutcome() throws {
        let fixture = try PolkamarktScreenFixture()
        XCTAssertEqual(
            try (0 ..< 4).map { try fixture.cell(3, $0).text },
            ["Buy YES with KUSD", "Buy NO with KUSD", "Sell YES for KUSD", "Sell NO for KUSD"]
        )
    }

    func testUnavailableTradeRowsExplainCapabilityFailure() throws {
        let fixture = try PolkamarktScreenFixture()
        for row in 0 ..< 4 {
            XCTAssertTrue(try fixture.cell(3, row).secondaryText?.contains("runtime") == true)
            let cell = fixture.controller.tableView(fixture.table, cellForRowAt: IndexPath(row: row, section: 3))
            XCTAssertEqual(cell.accessoryType, .none)
        }
    }

    func testAvailableTradeRowsExposeDisclosureAndRuntimeQuote() throws {
        let fixture = try PolkamarktScreenFixture(canTrade: true)
        for row in 0 ..< 4 {
            XCTAssertEqual(try fixture.cell(3, row).secondaryText, "Quote from the SORA runtime")
            let cell = fixture.controller.tableView(fixture.table, cellForRowAt: IndexPath(row: row, section: 3))
            XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
        }
    }

    func testTraderAndCreatorClaimRowsRemainDistinct() throws {
        let fixture = try PolkamarktScreenFixture()
        XCTAssertEqual(try fixture.cell(4).text, "Claim trader payout")
        XCTAssertEqual(try fixture.cell(4, 1).text, "Claim creator fees")
        XCTAssertNotEqual(try fixture.cell(4).secondaryText, try fixture.cell(4, 1).secondaryText)
    }

    func testClosedMarketTapDoesNotOfferQuoteOrSigning() throws {
        let fixture = try PolkamarktScreenFixture(current: "100", canTrade: true)
        fixture.attach(); defer { fixture.closeWindow() }
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 3))
        let alert = try XCTUnwrap(fixture.controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, "Market closed"); XCTAssertTrue(alert.textFields?.isEmpty ?? true)
        XCTAssertEqual(alert.actions.map(\.title), ["OK"])
    }

    func testMarketWithoutCloseBlockIsNotOpenAndOffersNoQuote() throws {
        let fixture = try PolkamarktScreenFixture(close: nil, canTrade: true)
        fixture.attach(); defer { fixture.closeWindow() }
        XCTAssertEqual(try fixture.cell(1).secondaryText, "Unknown")
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 3))
        let alert = try XCTUnwrap(fixture.controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, "Market status unavailable"); XCTAssertTrue(alert.textFields?.isEmpty ?? true)
        XCTAssertEqual(alert.actions.map(\.title), ["OK"])
    }

    func testUnsupportedRuntimeTapExplainsUnavailableTrading() throws {
        let fixture = try PolkamarktScreenFixture()
        fixture.attach(); defer { fixture.closeWindow() }
        fixture.controller.tableView(fixture.table, didSelectRowAt: IndexPath(row: 1, section: 3))
        let alert = try XCTUnwrap(fixture.controller.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, "Trading unavailable"); XCTAssertTrue(alert.textFields?.isEmpty ?? true)
    }

    func testHistoryProbabilityZero() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "0")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "YES 0%")
    }

    func testHistoryProbabilityOne() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "1")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "YES 100%")
    }

    func testHistoryProbabilityFraction() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "0.25")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "YES 25%")
    }

    func testHistoryProbabilityTrailingText() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "0.5junk")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "Probability unavailable")
    }

    func testHistoryProbabilityInvalid() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "invalid")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "Probability unavailable")
    }

    func testHistoryProbabilityNegative() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "-0.1")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "Probability unavailable")
    }

    func testHistoryProbabilityOverOne() async throws {
        let fixture = try PolkamarktScreenFixture(historyProbability: "1.2")
        try await fixture.waitForHistory()
        XCTAssertEqual(try fixture.cell(2).secondaryText, "Probability unavailable")
    }
}
