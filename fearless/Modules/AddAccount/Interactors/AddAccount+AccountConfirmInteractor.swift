import IrohaCrypto
import RobinHood
import SoraKeystore
import UIKit

// TODO: Check how to convert this to chain account import
extension AddAccount {
    final class AccountConfirmInteractor: BaseAccountConfirmInteractor {
        private(set) var settings: SelectedWalletSettings
        let eventCenter: EventCenterProtocol

        private var currentOperation: Operation?

        init(
            flow: AccountConfirmFlow,
            accountOperationFactory: MetaAccountOperationFactoryProtocol,
            accountRepository: AnyDataProviderRepository<MetaAccountModel>,
            operationManager: OperationManagerProtocol,
            settings: SelectedWalletSettings,
            eventCenter: EventCenterProtocol
        ) {
            self.settings = settings
            self.eventCenter = eventCenter

            super.init(
                flow: flow,
                accountOperationFactory: accountOperationFactory,
                accountRepository: accountRepository,
                operationManager: operationManager
            )
        }

        override func createAccountUsingOperation(_ importOperation: BaseOperation<MetaAccountModel>) {
            guard currentOperation == nil else {
                return
            }

            let saveOperation: ClosureOperation<MetaAccountModel> = ClosureOperation {
                try importOperation
                    .extractResultData(throwing: BaseOperationError.parentOperationCancelled)
            }

            saveOperation.completionBlock = { [weak self] in
                let result = saveOperation.result
                saveOperation.completionBlock = nil
                DispatchQueue.main.async {
                    self?.currentOperation = nil

                    switch result {
                    case .success:
                        do {
                            let accountItem = try importOperation
                                .extractResultData(throwing: BaseOperationError.parentOperationCancelled)
                            self?.settings.save(value: accountItem, runningCompletionIn: .main) { result in
                                switch result {
                                case let .success(savedAccount):
                                    (importOperation as? PersistenceBoundKeychainOperation)?.commitKeychainChanges()
                                    self?.eventCenter.notify(with: SelectedAccountChanged(account: savedAccount))
                                    self?.presenter?.didCompleteConfirmation()
                                case let .failure(error):
                                    do {
                                        try (importOperation as? PersistenceBoundKeychainOperation)?.rollbackKeychainChanges()
                                        self?.presenter?.didReceive(error: error)
                                    } catch {
                                        Logger.shared.error("Confirmation rollback failed: \(error.localizedDescription)")
                                        self?.presenter?.didReceive(error: error)
                                    }
                                }
                            }
                        } catch {
                            self?.presenter?.didReceive(error: error)
                        }

                    case let .failure(error):
                        self?.presenter?.didReceive(error: error)

                    case .none:
                        let error = BaseOperationError.parentOperationCancelled
                        self?.presenter?.didReceive(error: error)
                    }
                }
            }

            saveOperation.addDependency(importOperation)

            operationManager.enqueue(
                operations: [importOperation, saveOperation],
                in: .transient
            )
        }
    }
}
