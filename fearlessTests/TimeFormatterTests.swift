import XCTest
@testable import fearless

final class TimeFormatterTests: XCTestCase {
    func testZeroDuration() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 0), "00:00")
    }

    func testSubMinuteDuration() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 59), "00:59")
    }

    func testOneMinuteBoundary() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 60), "01:00")
    }

    func testMinutesAndSeconds() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 125), "02:05")
    }

    func testHourBoundaryKeepsElapsedMinutes() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 3600), "60:00")
    }

    func testLargeDuration() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: 6001), "100:01")
    }

    func testMaximumIntegerDurationDoesNotOverflow() {
        XCTAssertEqual(TimeFormatter.minutesSecondsString(from: Int.max), "153722867280912930:07")
    }
}
