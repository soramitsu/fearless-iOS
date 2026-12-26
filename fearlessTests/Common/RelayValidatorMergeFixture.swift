import BigInt
import IrohaCrypto
import RobinHood
import SSFUtils
import SSFModels
import XCTest
@testable import fearless

struct RelayValidatorMergeFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "validator", symbol: "VAL", precision: 2)
    let first = Data(repeating: 1, count: 32)
    let second = Data(repeating: 2, count: 32)
    let nominator = Data(repeating: 3, count: 32)

    func factory(
        registry: ChainRegistryProtocol = ChainRegistryProtocolStub(),
        validators: [EraValidatorInfo] = [],
        storage: StorageRequestFactoryProtocol? = nil
    ) -> RelaychainValidatorOperationFactory {
        let storage = storage ?? StorageRequestFactory(
            remoteFactory: StorageKeyFactory(), operationManager: OperationManager()
        )
        return RelaychainValidatorOperationFactory(
            asset: asset.asset, chain: asset.chain,
            eraValidatorService: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 10, validators: [])),
            rewardService: RewardCalculatorServiceStub(engine: RewardEngineFixture.relay(validators: validators)),
            storageRequestFactory: storage,
            identityOperationFactory: IdentityOperationFactory(requestFactory: storage),
            chainRegistry: registry
        )
    }

    func validator(
        _ id: Data, stake: BigUInt = 300, own: BigUInt = 100,
        commission: BigUInt = 200_000_000, blocked: Bool = false, nominated: Bool = true
    ) throws -> EraValidatorInfo {
        let exposures: [IndividualExposure]
        if nominated {
            let data = try JSONSerialization.data(withJSONObject: [
                "who": nominator.base64EncodedString(), "value": "200"
            ])
            exposures = try [JSONDecoder().decode(IndividualExposure.self, from: data)]
        } else {
            exposures = []
        }
        return EraValidatorInfo(
            accountId: id, exposure: ValidatorExposure(total: stake, own: own, others: exposures),
            prefs: ValidatorPrefs(commission: commission, blocked: blocked)
        )
    }

    func result<T>(_ value: T) -> BaseOperation<T> {
        let operation = BaseOperation<T>()
        operation.result = .success(value)
        return operation
    }

    func failure<T>() -> BaseOperation<T> {
        let operation = BaseOperation<T>()
        operation.result = .failure(NSError(domain: "fixture", code: 42))
        return operation
    }

    func merged(
        all: [EraValidatorInfo], elected: [EraValidatorInfo],
        maxNominators: UInt32? = 1, slashed: [Data] = [],
        identities: [String: AccountIdentity] = [:], onlyElected: Bool = false
    ) throws -> [ElectedValidatorInfo] {
        let factory = factory()
        let era = result(EraStakersInfo(activeEra: 10, validators: elected))
        let engine: RewardCalculatorEngineProtocol = RewardEngineFixture.relay(validators: all)
        let rewards = result(engine)
        let maximum: BaseOperation<UInt32> = maxNominators.map(result) ?? failure()
        let slashData = slashed.map { UnappliedSlash(validator: $0) }
        let slashes = result([StorageResponse(key: Data(), data: nil, value: slashData)])
        let identityOperation = result(identities)
        let operation: BaseOperation<[ElectedValidatorInfo]>
        if onlyElected {
            operation = factory.createElectedValidatorsMergeOperation(
                dependingOn: era, rewardOperation: rewards, maxNominatorsOperation: maximum,
                slashesOperation: slashes, identitiesOperation: identityOperation
            )
        } else {
            operation = factory.createAllValidatorsMergeOperation(
                dependingOn: result(all), electedValidatorOperation: era, rewardOperation: rewards,
                maxNominatorsOperation: maximum, slashesOperation: slashes,
                identitiesOperation: identityOperation
            )
        }
        operation.start()
        return try XCTUnwrap(operation.result).get()
    }

    func address(_ id: Data) throws -> String {
        try AddressFactory.address(for: id, chainFormat: asset.chain.chainFormat)
    }
}
