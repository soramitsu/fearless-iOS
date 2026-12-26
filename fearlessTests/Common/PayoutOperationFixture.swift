import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

struct PayoutValues {
    var totalReward: BigUInt? = 10000
    var totalStake: BigUInt = 400
    var ownStake: BigUInt = 100
    var commission: BigUInt = 200_000_000
    var totalPoints: UInt32 = 100
    var validatorPoints: UInt32 = 25
    var nominated = true
}

final class PayoutOperationFixture {
    let base = RelayValidatorMergeFixture()
    let storage = PoolOperationStorage()
    let identity = RelaySelectionIdentity()
    let runtime: StakingConstantRuntime
    let manager = OperationManager()
    let engine = MockConnection()
    var resolver: PayoutValidatorsFactoryProtocol?

    init() throws {
        var constants = StakingConstantRuntime.defaults
        constants[.historyDepth] = 3
        runtime = try StakingConstantRuntime(values: constants)
    }

    var service: PayoutRewardsService {
        PayoutRewardsService(
            chain: base.asset.chain,
            selectedAccountAddress: (try? base.address(base.nominator)) ?? "invalid",
            validatorsResolutionFactory: resolver,
            runtimeCodingService: runtime, storageRequestFactory: storage, engine: engine,
            operationManager: manager, identityOperationFactory: identity,
            payoutInfoFactory: NominatorPayoutInfoFactory(
                addressPrefix: 42, precision: 2, chainAsset: base.asset
            )
        )
    }

    func calculate(nominator: Bool = true, values: PayoutValues = PayoutValues()) throws -> PayoutInfo? {
        let validator = try base.validator(
            base.first, stake: values.totalStake, own: values.ownStake,
            commission: values.commission, nominated: values.nominated
        )
        let points = try JSONDecoder()
            .decode(EraRewardPoints.self, from: JSONSerialization.data(withJSONObject: [
                "total": String(values.totalPoints),
                "individual": [[base.first.base64EncodedString(), String(values.validatorPoints)]]
            ]))
        let distribution = ErasRewardDistribution(
            totalValidatorRewardByEra: values.totalReward.map { [7: $0] } ?? [:],
            validatorPointsDistributionByEra: [7: points]
        )
        let factory: PayoutInfoFactoryProtocol = nominator ?
            NominatorPayoutInfoFactory(addressPrefix: 42, precision: 2, chainAsset: base.asset) :
            ValidatorPayoutInfoFactory(chainAsset: base.asset)
        return try factory.calculate(
            for: nominator ? base.nominator : base.first, era: 7,
            validatorInfo: validator, erasRewardDistribution: distribution,
            identities: [base.address(base.first): AccountIdentity(name: "Validator", parentName: nil)]
        )
    }

    func ledger(stash: Data? = nil, claimed: [UInt32]) throws -> StakingLedger {
        try JSONDecoder().decode(StakingLedger.self, from: JSONSerialization.data(withJSONObject: [
            "stash": (stash ?? base.first).base64EncodedString(), "total": "400", "active": "400",
            "unlocking": [], "claimedRewards": claimed.map(String.init)
        ]))
    }

    func execute<T>(_ wrapper: CompoundOperationWrapper<T>, adding operations: [Operation] = []) throws -> T {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.addOperations(operations + wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }
}
