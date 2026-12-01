import Foundation
import RobinHood
import BigInt
import IrohaCrypto
import SSFModels

// For all the cases we suggest that parachains are disabled
// Thus, i_ideal = 0.1 and x_ideal = 0.75
final class SoraRewardCalculatorEngine: RewardCalculatorEngineProtocol {
    let rewardAssetRate: Decimal

    private let dayDurationInSeconds: TimeInterval = 60 * 60 * 24
    private let totalStakeByEra: [EraIndex: BigUInt]
    private let rewardPointsByEra: [EraIndex: EraRewardPoints]
    private let validatorRewardsByEra: [EraIndex: BigUInt]
    private var validators: [EraValidatorInfo] = []
    private let eraDurationInSeconds: TimeInterval
    private let chainAsset: ChainAsset
    private let rewardAssetPrecision: Int16

    private lazy var erasPerDay: Decimal = {
        guard eraDurationInSeconds > 0, eraDurationInSeconds.isFinite else { return .zero }
        let intervals = dayDurationInSeconds / eraDurationInSeconds
        return intervals.isFinite ? Decimal(intervals) : .zero
    }()

    init(
        totalStakeByEra: [EraIndex: BigUInt],
        rewardPointsByEra: [EraIndex: EraRewardPoints],
        validatorRewardsByEra: [EraIndex: BigUInt],
        validators: [EraValidatorInfo],
        chainAsset: ChainAsset,
        eraDurationInSeconds: TimeInterval,
        rewardAssetRate: Decimal = RewardCalculatorConstants.defaultRewardAssetRate,
        rewardAssetPrecision: Int16? = nil
    ) {
        self.totalStakeByEra = totalStakeByEra
        self.validatorRewardsByEra = validatorRewardsByEra
        self.rewardPointsByEra = rewardPointsByEra
        self.validators = validators
        self.eraDurationInSeconds = eraDurationInSeconds
        self.rewardAssetRate = rewardAssetRate
        self.chainAsset = chainAsset
        self.rewardAssetPrecision = rewardAssetPrecision ?? Int16(chainAsset.asset.precision)
    }

    func avgEarningTitle(locale: Locale) -> String {
        R.string.localizable.stakingRewardInfoAvg(preferredLanguages: locale.rLanguages)
    }

    func maxEarningsTitle(locale: Locale) -> String {
        R.string.localizable.stakingRewardInfoMax(preferredLanguages: locale.rLanguages)
    }

    func calculateEarnings(
        amount _: Decimal,
        validatorAccountId: AccountId,
        isCompound _: Bool,
        period: CalculationPeriod
    ) throws -> Decimal {
        guard let validator = validators.first(where: { $0.accountId == validatorAccountId }) else {
            throw RewardCalculatorEngineError.unexpectedValidator(accountId: validatorAccountId)
        }

        // The latest era is still running, so only the eras before it count. Without a finished era there is
        // nothing to average: `prefix(count - 1)` trapped on an empty history.
        let filteredRewardPointsByEra = rewardPointsByEra.sorted(by: { $0.key < $1.key }).dropLast()
        let filteredValidatorRewardsByEra = validatorRewardsByEra.sorted(by: { $0.key < $1.key }).dropLast()
        guard !filteredRewardPointsByEra.isEmpty, !filteredValidatorRewardsByEra.isEmpty else {
            throw RewardCalculatorEngineError.missingRewardHistory
        }
        let avgIndividualRewardPoint = filteredRewardPointsByEra
            .compactMap { $0.value.individual }
            .reduce([], +)
            .filter { $0.accountId == validatorAccountId }
            .map { Decimal($0.rewardPoint) }
        guard !individualPoints.isEmpty else { return .zero }
        let avgIndividualRewardPoint = individualPoints.reduce(.zero, +)
            / Decimal(filteredRewardPointsByEra.count)
        let totalPoints = filteredRewardPointsByEra.map { Decimal($0.value.total) }
        let eraRewardPointsTotal = totalPoints.reduce(.zero, +) / Decimal(totalPoints.count)
        let validatorOwnStake = Decimal.fromSubstrateAmount(
            validator.exposure.total,
            precision: Int16(chainAsset.asset.precision)
        ).or(.zero)
        guard eraRewardPointsTotal > 0, validatorOwnStake > 0 else { return .zero }
        let portion = avgIndividualRewardPoint / eraRewardPointsTotal
        let payouts = filteredValidatorRewardsByEra.map {
            Decimal.fromSubstrateAmount($0.value, precision: rewardAssetPrecision).or(.zero)
        }
        let averageValidatorPayoutDecimal = payouts.reduce(.zero, +) / Decimal(payouts.count)
        let averageValidatorRewardInVal = averageValidatorPayoutDecimal * portion
        let ownStakeInVal = validatorOwnStake * rewardAssetRate

        let comissionDecimal = Decimal.fromSubstratePerbill(value: validator.prefs.commission).or(0)
        let result = averageValidatorRewardInVal / ownStakeInVal * (1 - comissionDecimal)

        return result * erasPerDay * Decimal(period.inDays)
    }

    func calculateMaxEarnings(
        amount: Decimal,
        isCompound: Bool,
        period: CalculationPeriod
    ) -> Decimal {
        do {
            let electedValidators = validators.filter { $0.exposure.total > 0 }
            let validatorsEarnings = try electedValidators
                .compactMap {
                    try calculateEarnings(
                        amount: amount,
                        validatorAccountId: $0.accountId,
                        isCompound: isCompound,
                        period: period
                    )
                }
            return validatorsEarnings.max() ?? .zero
        } catch {
            return .zero
        }
    }

    func calculateAvgEarnings(
        amount: Decimal,
        isCompound: Bool,
        period: CalculationPeriod
    ) -> Decimal {
        do {
            let electedValidators = validators.filter { $0.exposure.total > 0 }
            guard !electedValidators.isEmpty else { return .zero }
            let validatorsEarnings = try electedValidators
                .compactMap {
                    try calculateEarnings(
                        amount: amount,
                        validatorAccountId: $0.accountId,
                        isCompound: isCompound,
                        period: period
                    )
                }

            return validatorsEarnings.sum() / Decimal(electedValidators.count)
        } catch {
            return .zero
        }
    }

    func calculatorReturn(
        isCompound: Bool,
        period: CalculationPeriod,
        type: RewardReturnType
    ) -> Decimal {
        switch type {
        case let .max(validatorId):
            if let validatorId = validatorId {
                return (try? calculateValidatorReturn(
                    validatorAccountId: validatorId,
                    isCompound: isCompound,
                    period: period
                )) ?? .zero
            } else {
                return calculateMaxEarnings(amount: 1.0, isCompound: isCompound, period: period)
            }
        case .avg:
            return calculateAvgEarnings(amount: 1.0, isCompound: isCompound, period: period)
        }
    }
}
