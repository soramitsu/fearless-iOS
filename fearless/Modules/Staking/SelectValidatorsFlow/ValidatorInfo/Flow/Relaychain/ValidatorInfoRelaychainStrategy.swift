import Foundation
import RobinHood
import SSFModels

protocol ValidatorInfoRelaychainStrategyOutput: AnyObject {
    func didReceiveValidatorInfo(_ validatorInfo: ValidatorInfoProtocol)
    func didReceiveError(_ error: Error)
    func didStartLoading()
}

final class ValidatorInfoRelaychainStrategy {
    private let chainAsset: ChainAsset
    private let wallet: MetaAccountModel
    private let validatorOperationFactory: ValidatorOperationFactoryProtocol
    private let operationManager: OperationManagerProtocol
    private let accountAddress: AccountAddress?
    private let validatorInfo: ValidatorInfoProtocol?
    private var requestGeneration = UUID()
    private weak var output: ValidatorInfoRelaychainStrategyOutput?

    init(
        validatorInfo: ValidatorInfoProtocol?,
        accountAddress: AccountAddress?,
        wallet: MetaAccountModel,
        chainAsset: ChainAsset,
        validatorOperationFactory: ValidatorOperationFactoryProtocol,
        operationManager: OperationManagerProtocol,
        output: ValidatorInfoRelaychainStrategyOutput?
    ) {
        self.validatorInfo = validatorInfo
        self.accountAddress = accountAddress
        self.wallet = wallet
        self.chainAsset = chainAsset
        self.validatorOperationFactory = validatorOperationFactory
        self.operationManager = operationManager
        self.output = output
    }

    private func fetchValidatorInfo() {
        let generation = UUID()
        requestGeneration = generation
        if let validatorInfo = validatorInfo {
            output?.didReceiveValidatorInfo(validatorInfo)
            return
        }

        do {
            guard let accountAddress = accountAddress,
                  let accountId = try? AddressFactory.accountId(from: accountAddress, chain: chainAsset.chain) else {
                throw (ChainAccountFetchingError.accountNotExists)
            }

            output?.didStartLoading()

            let operation = validatorOperationFactory.wannabeValidatorsOperation(for: [accountId])

            operation.targetOperation.completionBlock = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.requestGeneration == generation else { return }
                    do {
                        let validators = try operation.targetOperation.extractNoCancellableResultData()
                        let validator = validators.first {
                            (try? AddressFactory.accountId(from: $0.address, chain: self.chainAsset.chain)) == accountId
                        } ?? SelectedValidatorInfo(address: accountAddress, elected: false)
                        self.output?.didReceiveValidatorInfo(validator)
                    } catch {
                        self.output?.didReceiveError(error)
                    }
                }
            }

            operationManager.enqueue(operations: operation.allOperations, in: .transient)
        } catch {
            output?.didReceiveError(error)
        }
    }
}

extension ValidatorInfoRelaychainStrategy: ValidatorInfoStrategy {
    func setup() {
        fetchValidatorInfo()
    }

    func reload() {
        fetchValidatorInfo()
    }
}
