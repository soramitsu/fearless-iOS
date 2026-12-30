import Foundation
import RobinHood

protocol ValidatorSearchRelaychainStrategyOutput {
    func didReceiveValidatorInfo(_ validatorInfo: SelectedValidatorInfo?)
    func didReceiveError(_ error: Error)
}

final class ValidatorSearchRelaychainStrategy {
    private let validatorOperationFactory: ValidatorOperationFactoryProtocol
    private let operationManager: OperationManagerProtocol
    private let output: ValidatorSearchRelaychainStrategyOutput?
    private var requestId: UUID?
    private var currentOperation: CompoundOperationWrapper<[SelectedValidatorInfo]>?

    init(
        validatorOperationFactory: ValidatorOperationFactoryProtocol,
        operationManager: OperationManagerProtocol,
        output: ValidatorSearchRelaychainStrategyOutput?
    ) {
        self.validatorOperationFactory = validatorOperationFactory
        self.operationManager = operationManager
        self.output = output
    }

    deinit {
        cancelSearch()
    }

    func cancelSearch() {
        requestId = nil
        currentOperation?.cancel()
        currentOperation = nil
    }
}

extension ValidatorSearchRelaychainStrategy: ValidatorSearchStrategy {
    func performValidatorSearch(accountId: AccountId) {
        cancelSearch()
        let requestId = UUID()
        self.requestId = requestId

        let searchOperation = validatorOperationFactory
            .wannabeValidatorsOperation(for: [accountId])

        currentOperation = searchOperation

        let targetOperation = searchOperation.targetOperation
        targetOperation.completionBlock = { [weak self, weak operation = targetOperation] in
            DispatchQueue.main.async { [weak self, weak operation] in
                guard let self = self, self.requestId == requestId, let operation = operation else { return }
                self.currentOperation = nil
                self.requestId = nil

                do {
                    let result = try operation.extractNoCancellableResultData()
                    self.output?.didReceiveValidatorInfo(result.first)
                } catch {
                    self.output?.didReceiveError(error)
                }
            }
        }

        operationManager.enqueue(operations: searchOperation.allOperations, in: .transient)
    }
}
