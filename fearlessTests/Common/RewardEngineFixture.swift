import BigInt
import Foundation
import SSFModels
import XCTest
@testable import fearless

enum RewardEngineFixture {
    static let first = Data(repeating: 1, count: 32)
    static let second = Data(repeating: 2, count: 32)
    static let asset = SendPresenterFixture.chainAsset(chainId: "reward", symbol: "TOK", precision: 0)

    static func validator(
        _ id: Data = first,
        stake: BigUInt = 300,
        commission: BigUInt = 0
    ) -> EraValidatorInfo {
        EraValidatorInfo(
            accountId: id,
            exposure: ValidatorExposure(total: stake, own: stake, others: []),
            prefs: ValidatorPrefs(commission: commission, blocked: false)
        )
    }

    static var validators: [EraValidatorInfo] {
        [validator(), validator(second, stake: 200, commission: 200_000_000)]
    }

    static func points(
        total: UInt32 = 100,
        firstPoints: UInt32 = 30,
        secondPoints: UInt32 = 70
    ) throws -> EraRewardPoints {
        let object: [String: Any] = ["total": String(total), "individual": [
            [first.base64EncodedString(), String(firstPoints)],
            [second.base64EncodedString(), String(secondPoints)]
        ]]
        return try JSONDecoder().decode(
            EraRewardPoints.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
    }

    static func history(points: EraRewardPoints) -> [EraIndex: EraRewardPoints] {
        Dictionary(uniqueKeysWithValues: (1 ... 15).map { (EraIndex($0), points) })
    }

    static var rewards: [EraIndex: BigUInt] {
        Dictionary(uniqueKeysWithValues: (1 ... 15).map { (EraIndex($0), BigUInt(10)) })
    }

    static func relay(
        validators: [EraValidatorInfo] = RewardEngineFixture.validators,
        issuance: BigUInt = 1000,
        duration: TimeInterval = 43200
    ) -> RewardCalculatorEngine {
        RewardCalculatorEngine(
            chainId: "relay",
            assetPrecision: 0,
            totalIssuance: issuance,
            validators: validators,
            eraDurationInSeconds: duration
        )
    }

    static func portion(
        validators: [EraValidatorInfo] = RewardEngineFixture.validators,
        reward: BigUInt = 10,
        duration: TimeInterval = 86400
    ) -> PortionRewardCalculatorEngine {
        PortionRewardCalculatorEngine(
            chainId: "portion",
            assetPrecision: 0,
            averageTotalRewardsPerEra: reward,
            validators: validators,
            eraDurationInSeconds: duration
        )
    }

    static func reef(
        validators: [EraValidatorInfo] = RewardEngineFixture.validators,
        points: [EraIndex: EraRewardPoints]? = nil,
        rewards: [EraIndex: BigUInt] = RewardEngineFixture.rewards
    ) throws -> ReefRewardCalculatorEngine {
        ReefRewardCalculatorEngine(
            totalStakeByEra: [:],
            rewardPointsByEra: try points ?? history(points: self.points()),
            validatorRewardsByEra: rewards,
            validators: validators,
            chainAsset: asset
        )
    }

    static func sora(
        validators: [EraValidatorInfo] = RewardEngineFixture.validators,
        points: [EraIndex: EraRewardPoints]? = nil,
        rewards: [EraIndex: BigUInt] = RewardEngineFixture.rewards,
        duration: TimeInterval = 43200,
        rate: Decimal = 2
    ) throws -> SoraRewardCalculatorEngine {
        SoraRewardCalculatorEngine(
            totalStakeByEra: [:],
            rewardPointsByEra: try points ?? history(points: self.points()),
            validatorRewardsByEra: rewards,
            validators: validators,
            chainAsset: asset,
            eraDurationInSeconds: duration,
            rewardAssetRate: rate
        )
    }

    static func collator(_ id: Data, apr: Double) -> ParachainStakingCandidateInfo {
        ParachainStakingCandidateInfo(
            address: id.base64EncodedString(),
            owner: id,
            amount: .init(value: 100),
            metadata: nil,
            identity: nil,
            subqueryData: SubqueryCollatorAprInfo(
                collatorId: id.base64EncodedString(),
                apr: apr
            )
        )
    }

    static func parachain(
        staked: BigUInt = 500,
        issuance: BigUInt = 1000,
        collators: [ParachainStakingCandidateInfo]? = nil
    )
        -> ParachainRewardCalculatorEngine {
        ParachainRewardCalculatorEngine(
            chainId: "para",
            assetPrecision: 0,
            totalIssuance: issuance,
            totalStaked: staked,
            eraDurationInSeconds: 43200,
            commission: 0,
            collators: collators ?? [
                collator(first, apr: 4),
                collator(second, apr: 8)
            ]
        )
    }

    static func assertRate(
        _ value: Decimal,
        _ expected: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(value.isNaN, "Reward must be finite", file: file, line: line)
        XCTAssertEqual(
            NSDecimalNumber(decimal: value).doubleValue,
            expected,
            accuracy: 0.0000000001,
            file: file,
            line: line
        )
    }
}
