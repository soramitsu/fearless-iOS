import BigInt
import XCTest
@testable import fearless

final class RewardEngineBoundaryFollowupTests: XCTestCase {
    func testRelayCompoundReturnHandlesNonpositiveAndNonfiniteDurations() {
        for duration in [0, -1, Double.infinity, -Double.infinity, Double.nan] {
            let engine = RewardEngineFixture.relay(duration: duration)
            RewardEngineFixture.assertRate(
                engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
                0
            )
        }
    }

    func testRelayTinyDurationCannotOverflowTheCompoundingFrequency() {
        let engine = RewardEngineFixture.relay(duration: Double.leastNonzeroMagnitude)
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
    }

    func testPortionCompoundReturnHandlesNonpositiveAndNonfiniteDurations() {
        for duration in [0, -1, Double.infinity, -Double.infinity, Double.nan] {
            let engine = RewardEngineFixture.portion(duration: duration)
            RewardEngineFixture.assertRate(
                engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
                0
            )
        }
    }

    func testPortionTinyDurationCannotOverflowTheCompoundingFrequency() {
        let engine = RewardEngineFixture.portion(duration: Double.leastNonzeroMagnitude)
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
    }

    func testRelayCompoundingExponentCannotOverflowAcrossTheYear() {
        let engine = RewardEngineFixture.relay(duration: 1e-12)
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
    }

    func testPortionCompoundingExponentCannotOverflowAcrossTheYear() {
        let engine = RewardEngineFixture.portion(duration: 1e-12)
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
    }

    func testParachainNanAprCannotCrashMaximumEstimate() {
        let engine = RewardEngineFixture.parachain(collators: [RewardEngineFixture.collator(
            RewardEngineFixture.first,
            apr: .nan
        )])
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
    }

    func testParachainInfiniteAprCannotCrashMaximumEstimate() {
        let engine = RewardEngineFixture.parachain(collators: [RewardEngineFixture.collator(
            RewardEngineFixture.first,
            apr: .infinity
        )])
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
    }

    func testParachainValidMaximumIsIndependentOfMalformedCollatorOrdering() {
        let valid = RewardEngineFixture.collator(RewardEngineFixture.first, apr: 4)
        let malformed = RewardEngineFixture.collator(RewardEngineFixture.second, apr: .nan)
        for collators in [[valid, malformed], [malformed, valid]] {
            RewardEngineFixture.assertRate(
                RewardEngineFixture.parachain(collators: collators).calculatorReturn(
                    isCompound: false, period: .year, type: .max()
                ),
                0.04
            )
        }
    }

    func testSoraMissingValidatorPointsCountAsZeroForThatCompletedEra() throws {
        var points: [EraIndex: EraRewardPoints] = Dictionary(uniqueKeysWithValues: (1 ... 15).map {
            (EraIndex($0), EraRewardPoints(total: 100, individual: []))
        })
        points[1] = try RewardEngineFixture.points(firstPoints: 100, secondPoints: 0)
        let engine = try RewardEngineFixture.sora(
            validators: [RewardEngineFixture.validator(stake: 1)],
            points: points,
            duration: 86400,
            rate: 1
        )
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 10.0 / 14)
    }

    func testReefShortHistoryStillExcludesTheIncompleteLatestEra() throws {
        let points = try RewardEngineFixture.points()
        let engine = try RewardEngineFixture.reef(
            points: [1: points, 2: points],
            rewards: [1: 10, 2: 100_000]
        )
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0.01)
    }

    func testReefOnlyCurrentEraDoesNotInventCompletedHistoricalRewards() throws {
        let engine = try RewardEngineFixture.reef(
            points: [1: RewardEngineFixture.points()],
            rewards: [1: 100_000]
        )
        XCTAssertThrowsError(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        )) { error in
            guard case ReefRewardCalculatorEngineError.noData = error
            else { return XCTFail("Wrong error") }
        }
    }
}
