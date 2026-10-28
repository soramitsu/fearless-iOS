@testable import fearless
import SSFModels

final class PoolMainServiceFactory: StakingServiceFactoryProtocol {
    let era = RewardEraService()
    let reward = PoolMainReward()
    var chains: [String] = []
    func createEraValidatorService(for chain: ChainModel) throws -> EraValidatorServiceProtocol {
        chains.append(chain.chainId); return era
    }

    func createRewardCalculatorService(
        for _: ChainAsset,
        assetPrecision _: Int16,
        validatorService _: EraValidatorServiceProtocol,
        collatorOperationFactory _: ParachainCollatorOperationFactory?
    ) throws
        -> RewardCalculatorServiceProtocol { reward }
}
