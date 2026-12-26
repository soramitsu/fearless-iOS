import UIKit
import XCTest
import SSFUtils
@testable import fearless

@MainActor
final class PolkamarktPositionsScreenContractTests: XCTestCase {
    func testPositionsAndActivityHaveDistinctSections() {
        let fixture = PolkamarktPositionsScreenFixture()
        let controller = fixture.controller
        XCTAssertEqual(controller.title, "Positions & activity")
        XCTAssertEqual(controller.numberOfSections(in: controller.tableView), 2)
        XCTAssertEqual(controller.tableView(controller.tableView, titleForHeaderInSection: 0), "Your positions")
        XCTAssertEqual(controller.tableView(controller.tableView, titleForHeaderInSection: 1), "Indexed trade activity")
    }

    func testPositionUsesExactMarketAndUppercaseOutcome() async throws {
        let fixture = PolkamarktPositionsScreenFixture()
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(0).text, "Market #17 · YES")
    }

    func testRawPositionSharesUseTokenPrecision() async throws {
        let fixture = PolkamarktPositionsScreenFixture()
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(0).secondaryText, "1.5 shares · open")
    }

    func testSmallestShareDoesNotRoundToZero() async throws {
        let value = PolkamarktPositionsScreenFixture.position(shares: "1")
        let fixture = PolkamarktPositionsScreenFixture(positions: [value])
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(0).secondaryText, "0.000000000000000001 shares · open")
    }

    func testPositionStatusRemainsVisibleAfterResolution() async throws {
        let value = PolkamarktPositionsScreenFixture.position(status: "resolved")
        let fixture = PolkamarktPositionsScreenFixture(positions: [value])
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(0).secondaryText, "1.5 shares · resolved")
    }

    func testMultiplePositionsRemainSeparateRows() async throws {
        var second = PolkamarktPositionsScreenFixture.position()
        second["id"] = "position-18-no"; second["marketId"] = "18"; second["outcome"] = "no"
        let fixture = PolkamarktPositionsScreenFixture(positions: [PolkamarktPositionsScreenFixture.position(), second])
        try await fixture.waitForContent()
        XCTAssertEqual(fixture.controller.tableView(fixture.controller.tableView, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(try fixture.cell(0, 1).text, "Market #18 · NO")
    }

    func testActivityDescribesTradeDirectionAndOutcome() async throws {
        let fixture = PolkamarktPositionsScreenFixture()
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(1).text, "Buy NO · market #17")
    }

    func testTradeAmountsAndFeeUseIndependentRawValues() async throws {
        let fixture = PolkamarktPositionsScreenFixture()
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(1).secondaryText, "2 KUSD · 3 shares · fee 0.25 KUSD · block 15")
    }

    func testSellDirectionIsNotRenderedAsBuy() async throws {
        let fixture = PolkamarktPositionsScreenFixture(trades: [PolkamarktPositionsScreenFixture.trade(side: "sell")])
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(1).text, "Sell NO · market #17")
    }

    func testActivityIsNewestFirstByNumericBlock() async throws {
        let fixture = PolkamarktPositionsScreenFixture(trades: [
            PolkamarktPositionsScreenFixture.trade(block: "9"), PolkamarktPositionsScreenFixture.trade(block: "10")
        ])
        try await fixture.waitForContent()
        XCTAssertTrue(try fixture.cell(1).secondaryText?.hasSuffix("block 10") == true)
        XCTAssertTrue(try fixture.cell(1, 1).secondaryText?.hasSuffix("block 9") == true)
    }

    func testLargeBlockNumberKeepsItsDigits() async throws {
        let value = PolkamarktPositionsScreenFixture.trade(block: "9007199254740993")
        let fixture = PolkamarktPositionsScreenFixture(trades: [value])
        try await fixture.waitForContent()
        XCTAssertTrue(try fixture.cell(1).secondaryText?.hasSuffix("block 9007199254740993") == true)
    }

    func testEmptyPositionsDoNotHideExistingActivity() async throws {
        let fixture = PolkamarktPositionsScreenFixture(positions: [])
        try await fixture.waitForContent(section: 1, text: "Buy NO · market #17")
        XCTAssertEqual(try fixture.cell(0).text, "No Polkamarkt positions")
        XCTAssertEqual(try fixture.cell(1).text, "Buy NO · market #17")
    }

    func testEmptyActivityDoesNotHideExistingPositions() async throws {
        let fixture = PolkamarktPositionsScreenFixture(trades: [])
        try await fixture.waitForContent()
        XCTAssertEqual(try fixture.cell(1).text, "No indexed trade activity")
        XCTAssertEqual(try fixture.cell(0).text, "Market #17 · YES")
    }

    func testPositionsAndActivityUseSameConcreteWalletAddress() async throws {
        let fixture = PolkamarktPositionsScreenFixture()
        try await fixture.waitForContent()
        let accounts = await fixture.transport.accounts
        XCTAssertEqual(accounts.count, 2)
        let expected = try XCTUnwrap(fixture.wallet.substrateAccountId)
            .toAddress(using: fearless.ChainFormat.substrate(0))
        XCTAssertEqual(accounts, [expected, expected])
    }
}
