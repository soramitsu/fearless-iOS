import Foundation
import RobinHood
import IrohaCrypto
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

extension RelaychainValidatorOperationFactory {
    func createStatusesOperation(
        for validatorIds: [AccountId],
        electedValidatorsOperation: BaseOperation<EraStakersInfo>,
        nominatorAddress: AccountAddress
    ) -> CompoundOperationWrapper<[ValidatorMyNominationStatus]> {
        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chain.chainId) else {
            return CompoundOperationWrapper.createWithError(ChainRegistryError.runtimeMetadaUnavailable)
        }

        let runtimeOperation = runtimeService.fetchCoderFactoryOperation()

        let maxNominatorsOperation: BaseOperation<UInt32> =
            createConstOperation(
                dependingOn: runtimeOperation,
                path: .maxNominatorRewardedPerValidator
            )

        maxNominatorsOperation.addDependency(runtimeOperation)

        let statusesOperation = ClosureOperation<[ValidatorMyNominationStatus]> { [weak self] in
            guard let strongSelf = self else {
                return []
            }

            let allElectedValidators = try electedValidatorsOperation.extractNoCancellableResultData()
            let nominatorId = try AddressFactory.accountId(from: nominatorAddress, chain: strongSelf.chain)
            let maxNominators = try? maxNominatorsOperation.extractNoCancellableResultData()

            return validatorIds.enumerated().map { _, accountId in
                if let electedValidator = allElectedValidators.validators
                    .first(where: { $0.accountId == accountId }) {
                    let nominators = electedValidator.exposure.others
                    if let index = nominators.firstIndex(where: { $0.who == nominatorId }),
                       let amountDecimal = Decimal.fromSubstrateAmount(
                           nominators[index].value,
                           precision: Int16(strongSelf.asset.precision)
                       ) {
                        let isRewarded = index < maxNominators.or(UInt32.max)
                        let allocation = ValidatorTokenAllocation(amount: amountDecimal, isRewarded: isRewarded)
                        return .active(allocation: allocation)
                    } else {
                        return .elected
                    }
                } else {
                    return .unelected
                }
            }
        }

        statusesOperation.addDependency(maxNominatorsOperation)

        return CompoundOperationWrapper(
            targetOperation: statusesOperation,
            dependencies: [runtimeOperation, maxNominatorsOperation]
        )
    }

    func createAllValidatorsMergeOperation(
        dependingOn allValidatorsOperation: BaseOperation<[EraValidatorInfo]>,
        electedValidatorOperation: BaseOperation<EraStakersInfo>,
        rewardOperation: BaseOperation<RewardCalculatorEngineProtocol>,
        maxNominatorsOperation: BaseOperation<UInt32>,
        slashesOperation: UnappliedSlashesOperation,
        identitiesOperation: BaseOperation<[String: AccountIdentity]>
    ) -> BaseOperation<[ElectedValidatorInfo]> {
        let chainFormat = chain.chainFormat

        return ClosureOperation<[ElectedValidatorInfo]> {
            let eraStakersInfo = try electedValidatorOperation.extractNoCancellableResultData()
            let allValidators = try allValidatorsOperation.extractNoCancellableResultData()
            let maxNominators = try? maxNominatorsOperation.extractNoCancellableResultData()
            let slashings = try slashesOperation.extractNoCancellableResultData()
            let identities = try identitiesOperation.extractNoCancellableResultData()
            let calculator = try rewardOperation.extractNoCancellableResultData()

            let slashed: Set<Data> = slashings.reduce(into: Set<Data>()) { result, slashInEra in
                slashInEra.value?.forEach { slash in
                    result.insert(slash.validator)
                }
            }

            let electedValidators = try eraStakersInfo.validators.map { validator in
                let hasSlashes = slashed.contains(validator.accountId)

                let address = try AddressFactory.address(
                    for: validator.accountId,
                    chainFormat: chainFormat
                )

                let validatorReturn = try? calculator.calculateValidatorReturn(
                    validatorAccountId: validator.accountId,
                    isCompound: false,
                    period: .year
                )

                return try ElectedValidatorInfo(
                    validator: validator,
                    identity: identities[address],
                    stakeReturn: validatorReturn.or(.zero),
                    hasSlashes: hasSlashes,
                    maxNominatorsRewarded: maxNominators,
                    chainFormat: chainFormat,
                    blocked: validator.prefs.blocked,
                    precision: Int16(self.asset.precision),
                    elected: true
                )
            }

            let electedIds = eraStakersInfo.validators.compactMap { $0.accountId }
            let notElectedValidators = try allValidators
                .filter { !electedIds.contains($0.accountId) }
                .compactMap { validator in
                    let hasSlashes = slashed.contains(validator.accountId)

                    let address = try AddressFactory.address(
                        for: validator.accountId,
                        chainFormat: chainFormat
                    )

                    let validatorReturn = try? calculator
                        .calculateValidatorReturn(
                            validatorAccountId: validator.accountId,
                            isCompound: false,
                            period: .year
                        )

                    return try ElectedValidatorInfo(
                        validator: validator,
                        identity: identities[address],
                        stakeReturn: validatorReturn.or(.zero),
                        hasSlashes: hasSlashes,
                        maxNominatorsRewarded: maxNominators,
                        chainFormat: chainFormat,
                        blocked: validator.prefs.blocked,
                        precision: Int16(self.asset.precision),
                        elected: false
                    )
                }

            return [electedValidators, notElectedValidators].reduce([], +)
        }
    }

    func createElectedValidatorsMergeOperation(
        dependingOn eraValidatorsOperation: BaseOperation<EraStakersInfo>,
        rewardOperation: BaseOperation<RewardCalculatorEngineProtocol>,
        maxNominatorsOperation: BaseOperation<UInt32>,
        slashesOperation: UnappliedSlashesOperation,
        identitiesOperation: BaseOperation<[String: AccountIdentity]>
    ) -> BaseOperation<[ElectedValidatorInfo]> {
        let chainFormat = chain.chainFormat

        return ClosureOperation<[ElectedValidatorInfo]> {
            let electedInfo = try eraValidatorsOperation.extractNoCancellableResultData()
            let maxNominators = try? maxNominatorsOperation.extractNoCancellableResultData()
            let slashings = try slashesOperation.extractNoCancellableResultData()
            let identities = try identitiesOperation.extractNoCancellableResultData()
            let calculator = try rewardOperation.extractNoCancellableResultData()

            let slashed: Set<Data> = slashings.reduce(into: Set<Data>()) { result, slashInEra in
                slashInEra.value?.forEach { slash in
                    result.insert(slash.validator)
                }
            }

            return try electedInfo.validators.map { validator in
                let hasSlashes = slashed.contains(validator.accountId)

                let address = try AddressFactory.address(
                    for: validator.accountId,
                    chainFormat: chainFormat
                )

                let validatorReturn = try? calculator
                    .calculateValidatorReturn(
                        validatorAccountId: validator.accountId,
                        isCompound: false,
                        period: .year
                    )

                return try ElectedValidatorInfo(
                    validator: validator,
                    identity: identities[address],
                    stakeReturn: validatorReturn.or(.zero),
                    hasSlashes: hasSlashes,
                    maxNominatorsRewarded: maxNominators,
                    chainFormat: chainFormat,
                    blocked: validator.prefs.blocked,
                    precision: Int16(self.asset.precision),
                    elected: true
                )
            }
        }
    }
}
