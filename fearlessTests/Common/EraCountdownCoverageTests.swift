import XCTest
@testable import fearless

final class EraCountdownCoverageTests: XCTestCase {
    func testCurrentAndPastErasHaveNoRemainingTime() {
        let value = countdown()
        XCTAssertEqual(value.timeIntervalTillStart(targetEra: 3), 0)
        XCTAssertEqual(value.timeIntervalTillStart(targetEra: 2), 0)
    }

    func testNextEraUsesRemainingSlotsAndMillisecondBlockTime() {
        XCTAssertEqual(countdown().timeIntervalTillNextActiveEraStart(), 210, accuracy: 1)
    }

    func testLaterEraAddsWholeEraDurations() {
        XCTAssertEqual(countdown().timeIntervalTillStart(targetEra: 5), 570, accuracy: 1)
    }

    func testEraSetTimeSubtractsOneSessionAndClampsAtZero() {
        XCTAssertEqual(countdown().timeIntervalTillNextCurrentEraSet(), 150, accuracy: 1)
        XCTAssertEqual(countdown().timeIntervalTillSet(targetEra: 3), 0)
    }

    func testElapsedWallTimeReducesRemainingDuration() {
        XCTAssertEqual(
            countdown(createdAt: Date(timeIntervalSinceNow: -30)).timeIntervalTillNextActiveEraStart(),
            180,
            accuracy: 1
        )
        XCTAssertEqual(
            countdown(createdAt: Date(timeIntervalSinceNow: -1000)).timeIntervalTillNextActiveEraStart(),
            0
        )
    }

    func testGenesisSlotOffsetDoesNotChangeSessionProgress() {
        let value = countdown(currentSlot: 1205, genesisSlot: 1000)
        XCTAssertEqual(value.timeIntervalTillNextActiveEraStart(), 210, accuracy: 1)
    }

    func testEarlierCurrentSessionReturnsNoCountdownInsteadOfUnderflowing() {
        XCTAssertEqual(countdown(currentSession: 17).timeIntervalTillNextActiveEraStart(), 0)
    }

    func testSlotEarlierThanSessionStartReturnsNoCountdown() {
        XCTAssertEqual(countdown(currentSlot: 199).timeIntervalTillNextActiveEraStart(), 0)
    }

    func testOverflowingGenesisOffsetReturnsNoCountdownInsteadOfCrashing() {
        XCTAssertEqual(
            countdown(currentSlot: UInt64.max, genesisSlot: UInt64.max).timeIntervalTillNextActiveEraStart(),
            0
        )
    }

    func testMaximumEraHasNoRepresentableNextEra() {
        let value = countdown(activeEra: UInt32.max, currentEra: UInt32.max)
        XCTAssertEqual(value.timeIntervalTillNextActiveEraStart(), 0)
        XCTAssertEqual(value.timeIntervalTillNextCurrentEraSet(), 0)
    }

    func testZeroSessionOrBlockDurationDoesNotCreateInvalidTime() {
        XCTAssertEqual(countdown(sessionLength: 0, currentSlot: 0).timeIntervalTillNextActiveEraStart(), 0)
        XCTAssertEqual(countdown(blockTime: 0).timeIntervalTillNextActiveEraStart(), 0)
    }
}

private extension EraCountdownCoverageTests {
    func countdown(
        activeEra: UInt32 = 3,
        currentEra: UInt32 = 3,
        currentSession: UInt32 = 20,
        sessionLength: UInt32 = 10,
        currentSlot: UInt64 = 205,
        genesisSlot: UInt64 = 0,
        blockTime: UInt32 = 6000,
        createdAt: Date = Date()
    ) -> EraCountdown {
        EraCountdown(
            activeEra: activeEra,
            currentEra: currentEra,
            eraLength: 6,
            sessionLength: sessionLength,
            activeEraStartSessionIndex: 18,
            currentSessionIndex: currentSession,
            currentSlot: currentSlot,
            genesisSlot: genesisSlot,
            blockCreationTime: blockTime,
            createdAtDate: createdAt
        )
    }
}
