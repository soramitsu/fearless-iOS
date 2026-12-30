import SoraFoundation
import SSFModels
import Foundation
@testable import fearless

final class RewardDestModelOutput: RewardDestinationViewModelFactoryProtocol {
    var rewards: [CalculatedReward?] = []
    var addresses: [String] = []
    var titles: [String] = []
    var failPayout = false
    func createRestake(from model: CalculatedReward?, priceData _: PriceData?)
        -> LocalizableResource<RewardDestinationViewModelProtocol> {
        rewards.append(model)
        return LocalizableResource { _ in RewardDestinationViewModel(rewardViewModel: nil, type: .restake) }
    }

    func createPayout(
        from model: CalculatedReward?,
        priceData _: PriceData?,
        address: String,
        title: String
    ) throws
        -> LocalizableResource<RewardDestinationViewModelProtocol> {
        if failPayout { throw NSError(domain: "reward-render", code: 1) }
        rewards.append(model); addresses.append(address); titles.append(title)
        return LocalizableResource { _ in
            RewardDestinationViewModel(
                rewardViewModel: nil,
                type: .payout(icon: nil, title: title, address: address)
            )
        }
    }
}

final class RewardDestModelCalculator: RewardCalculatorEngineProtocol {
    let rewardAssetRate: Decimal = 2
    var unavailable = Set<Data>()
    var bondedValidators: [Data] = []
    var maxRequests: [Bool] = []
    var failBonded = false
    func calculateEarnings(
        amount: Decimal,
        validatorAccountId: Data,
        isCompound: Bool,
        period _: CalculationPeriod
    ) throws -> Decimal {
        if unavailable.contains(validatorAccountId) || (failBonded && amount != 1) {
            throw RewardCalculatorEngineError.unexpectedValidator(accountId: validatorAccountId)
        }
        if amount == 1 { return validatorAccountId == RewardEngineFixture.first ? 0.1 : 0.2 }
        bondedValidators.append(validatorAccountId)
        return isCompound ? 40 : 30
    }

    func calculateMaxEarnings(amount _: Decimal, isCompound: Bool, period _: CalculationPeriod) -> Decimal {
        maxRequests.append(isCompound); return isCompound ? 20 : 10
    }

    func calculateAvgEarnings(amount _: Decimal, isCompound _: Bool, period _: CalculationPeriod) -> Decimal { 0 }
    func calculatorReturn(isCompound: Bool, period _: CalculationPeriod, type _: RewardReturnType) -> Decimal {
        isCompound ? 0.3 : 0.2
    }

    func maxEarningsTitle(locale _: Locale) -> String { "maximum" }
    func avgEarningTitle(locale _: Locale) -> String { "average" }
}
