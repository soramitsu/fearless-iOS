import XCTest
@testable import fearless

final class AnalyticsPeriodCoverageTests: XCTestCase {
    func testDailyPeriodsIncludeTheFirstSecondOfTheirStartDay() {
        let calendar = Calendar(identifier: .gregorian)
        for period in [AnalyticsPeriod.week, .month] {
            let range = period.dateRangeTillNow(startDate: Date(), endDate: Date(), calendar: calendar)
            XCTAssertEqual(range.0, calendar.startOfDay(for: range.0))
            XCTAssertEqual(calendar.component(.second, from: range.1), 59)
        }
    }

    func testMonthlyPeriodsIncludeTheWholeFinalDay() throws {
        let calendar = Calendar(identifier: .gregorian)
        let month = try XCTUnwrap(calendar.dateInterval(of: .month, for: Date()))
        for period in [AnalyticsPeriod.year, .all] {
            let range = period.dateRangeTillNow(startDate: month.start, endDate: Date(), calendar: calendar)
            XCTAssertEqual(range.1, month.end.addingTimeInterval(-1))
        }
    }

    func testYearStartsOnFirstDayOfTheFirstOfTwelveCalendarMonths() throws {
        let calendar = Calendar(identifier: .gregorian)
        let month = try XCTUnwrap(calendar.dateInterval(of: .month, for: Date()))
        let expected = try XCTUnwrap(calendar.date(byAdding: .month, value: -11, to: month.start))
        let range = AnalyticsPeriod.year.dateRangeTillNow(startDate: Date(), endDate: Date(), calendar: calendar)
        XCTAssertEqual(range.0, expected)
    }

    func testAllTimeBarsCountCalendarMonthsEvenWhenDayNumbersDiffer() throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        XCTAssertEqual(AnalyticsPeriod.all.chartBarsCount(startDate: start, endDate: end, calendar: calendar), 3)
    }

    func testReversedAllTimeRangeHasNoBarsInsteadOfNegativeRange() throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        XCTAssertEqual(AnalyticsPeriod.all.chartBarsCount(startDate: start, endDate: end, calendar: calendar), 0)
    }
}
