import XCTest
@testable import fearless

final class TimeIntervalConversionContractTests: XCTestCase {
    func testStandardDurationUnitsUseThirtyDaysForTheMonthEstimate() {
        XCTAssertEqual(TimeInterval.secondsInHour, 3600)
        XCTAssertEqual(TimeInterval.secondsInDay, 24 * 3600)
        XCTAssertEqual(TimeInterval.secondsInWeek, 7 * 24 * 3600)
        XCTAssertEqual(TimeInterval.secondsInMonth, 30 * 24 * 3600)
    }

    func testIntervalsPerDayPreserveWholeIntervalTruncation() {
        XCTAssertEqual(TimeInterval(3600).intervalsInDay, 24)
        XCTAssertEqual(TimeInterval(43200).intervalsInDay, 2)
        XCTAssertEqual(TimeInterval(50000).intervalsInDay, 1)
        XCTAssertEqual(TimeInterval(172_800).intervalsInDay, 0)
    }

    func testUnrepresentableAndInvalidFrequenciesReturnZero() {
        for value in [0, -1, Double.nan, Double.infinity, -Double.infinity, Double.leastNonzeroMagnitude] {
            XCTAssertEqual(value.intervalsInDay, 0)
        }
    }
}
