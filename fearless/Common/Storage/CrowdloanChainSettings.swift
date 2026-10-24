import Foundation
import SoraKeystore
import RobinHood
import SSFModels

final class CrowdloanChainSettings: PersistentValueSettings<ChainModel> {
    let settings: SettingsManagerProtocol
    let operationQueue: OperationQueue

    init(
        storageFacade: StorageFacadeProtocol,
        settings: SettingsManagerProtocol,
        operationQueue: OperationQueue
    ) {
        self.settings = settings
        self.operationQueue = operationQueue

        super.init(storageFacade: storageFacade)
    }

    override func performSetup(completionClosure: @escaping (Result<ChainModel?, Error>) -> Void) {
        let maybeChainId = settings.crowdloanChainId

        let filter: NSPredicate = {
            if let chainId = maybeChainId {
                return NSCompoundPredicate(orPredicateWithSubpredicates: [
                    NSPredicate.chainBy(identifier: chainId),
                    NSPredicate.relayChains()
                ])

            } else {
                return NSPredicate.relayChains()
            }
        }()

        let factory = ChainRepositoryFactory(storageFacade: storageFacade)
        let repository = AnyDataProviderRepository(factory.createRepository(for: filter))

        let fetchOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())

        let mappingOperation = ClosureOperation<ChainModel?> {
            let chains = try fetchOperation.extractNoCancellableResultData()

            if let selectedChain = chains.first(where: { $0.chainId == maybeChainId && !$0.disabled }) {
                return selectedChain
            }

            // A disabled network is never returned. A saved one stays saved, so it returns with its network.
            guard let firstRelayChain = chains.first(where: { $0.hasCrowdloans && !$0.disabled }) else {
                return nil
            }

            if !chains.contains(where: { $0.chainId == maybeChainId && $0.disabled }) {
                self.settings.crowdloanChainId = firstRelayChain.chainId
            }

            return firstRelayChain
        }

        mappingOperation.addDependency(fetchOperation)

        mappingOperation.completionBlock = {
            do {
                let result = try mappingOperation.extractNoCancellableResultData()
                completionClosure(.success(result))
            } catch {
                completionClosure(.failure(error))
            }
        }

        operationQueue.addOperations([fetchOperation, mappingOperation], waitUntilFinished: false)
    }

    override func performSave(
        value: ChainModel,
        completionClosure: @escaping (Result<ChainModel, Error>
        ) -> Void
    ) {
        settings.crowdloanChainId = value.chainId
        completionClosure(.success(value))
    }
}
