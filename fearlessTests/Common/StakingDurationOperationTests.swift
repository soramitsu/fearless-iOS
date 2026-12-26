import XCTest
@testable import fearless

final class StakingDurationOperationTests: XCTestCase {
    func testSessionEraAndUnlockPeriodsUseMillisecondsOnce() throws {
        let result = try duration()
        XCTAssertEqual(result.session, 60)
        XCTAssertEqual(result.era, 360)
        XCTAssertEqual(result.unlocking, 10080)
    }

    func testFractionalSecondBlockTimesArePreserved() throws {
        let result = try duration(changes: [.babeBlockTime: 1500, .sessionLength: 3])
        XCTAssertEqual(result.session, 4.5)
        XCTAssertEqual(result.era, 27)
        XCTAssertEqual(result.unlocking, 756)
    }

    func testZeroEpochLengthDoesNotInventDuration() throws {
        let result = try duration(changes: [.sessionLength: 0])
        XCTAssertEqual(result.session, 0)
        XCTAssertEqual(result.era, 0)
        XCTAssertEqual(result.unlocking, 0)
    }

    func testZeroSessionsPerEraKeepsSessionButZeroesEraAndUnlocking() throws {
        let result = try duration(changes: [.eraLength: 0])
        XCTAssertEqual(result.session, 60)
        XCTAssertEqual(result.era, 0)
        XCTAssertEqual(result.unlocking, 0)
    }

    func testZeroBondingDurationKeepsEraButZeroesUnlocking() throws {
        let result = try duration(changes: [.lockUpPeriod: 0])
        XCTAssertEqual(result.era, 360)
        XCTAssertEqual(result.unlocking, 0)
    }

    func testMissingRequiredConstantFailsInsteadOfInventingTime() throws {
        for path in [ConstantCodingPath.babeBlockTime, .sessionLength, .eraLength, .lockUpPeriod] {
            var values = StakingConstantRuntime.defaults
            values[path] = nil
            let runtime = try StakingConstantRuntime(values: values)
            XCTAssertThrowsError(try RelayValidatorMergeFixture().execute(
                StakingDurationOperationFactory().createDurationOperation(from: runtime)
            ))
        }
    }

    func testRuntimeFailurePreservesOriginalError() throws {
        let runtime = try StakingConstantRuntime()
        runtime.failure = NSError(domain: "duration runtime", code: 9)
        XCTAssertThrowsError(try RelayValidatorMergeFixture().execute(
            StakingDurationOperationFactory().createDurationOperation(from: runtime)
        )) { XCTAssertEqual(($0 as NSError).domain, "duration runtime") }
    }

    func testLongEpochDoesNotOverflowUInt32Milliseconds() throws {
        let result = try duration(changes: [.sessionLength: 1_000_000])
        XCTAssertEqual(result.session, 6_000_000)
        XCTAssertEqual(result.era, 36_000_000)
        XCTAssertEqual(result.unlocking, 1_008_000_000)
    }

    private func duration(changes: [ConstantCodingPath: UInt32] = [:]) throws -> StakingDuration {
        let values = StakingConstantRuntime.defaults.merging(changes) { _, new in new }
        return try RelayValidatorMergeFixture().execute(
            StakingDurationOperationFactory()
                .createDurationOperation(from: StakingConstantRuntime(values: values))
        )
    }
}
