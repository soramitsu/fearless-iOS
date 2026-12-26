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
}
