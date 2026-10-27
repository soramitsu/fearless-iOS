import XCTest
@testable import fearless

final class PayoutHistoryRangeTests: XCTestCase {
    func testHistoryWindowExcludesTheCurrentActiveEra() {
        let history = ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 3)
        XCTAssertEqual(history.eraList, [7, 8, 9])
    }

    func testShortChainClampsHistoryStartToGenesis() {
        let history = ChainHistoryRange(currentEra: 2, activeEra: 2, historyDepth: 84)
        XCTAssertEqual(history.eraList, [0, 1])
    }

    func testFirstCompletedEraIncludesGenesisExactlyOnce() {
        let history = ChainHistoryRange(currentEra: 1, activeEra: 1, historyDepth: 84)
        XCTAssertEqual(history.eraList, [0])
    }

    func testGenesisHasNoCompletedEra() {
        let history = ChainHistoryRange(currentEra: 0, activeEra: 0, historyDepth: 84)
        XCTAssertTrue(history.eraList.isEmpty)
    }

    func testMaximumEraIndexKeepsTheFiniteHistoryWindow() {
        let history = ChainHistoryRange(currentEra: .max, activeEra: .max, historyDepth: 3)
        XCTAssertEqual(history.eraList, [UInt32.max - 3, UInt32.max - 2, UInt32.max - 1])
    }

    func testEmptyHistoryWindowDoesNotConstructAnInvalidClosedRange() {
        let history = ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 0)
        XCTAssertTrue(history.eraList.isEmpty)
    }
}
