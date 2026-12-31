import UIKit
import RobinHood
import SSFModels

final class ContactsInteractor {
    enum Constants {
        static let recentTransfersCount: Int = 50
    }

    // MARK: - Private properties

    private var currentLoad: UUID?
    private weak var output: ContactsInteractorOutput?
    private let repository: AnyDataProviderRepository<Contact>
    private let operationQueue: OperationQueue
    private let historyOperationFactory: HistoryOperationFactoryProtocol
    private let wallet: MetaAccountModel
    private let source: ContactSource
    private(set) var dataLoadingState: WalletTransactionHistoryDataState = .waitingCached

    init(
        repository: AnyDataProviderRepository<Contact>,
        operationQueue: OperationQueue,
        historyOperationFactory: HistoryOperationFactoryProtocol,
        wallet: MetaAccountModel,
        source: ContactSource
    ) {
        self.repository = repository
        self.operationQueue = operationQueue
        self.historyOperationFactory = historyOperationFactory
        self.wallet = wallet
        self.source = source
    }
}

// MARK: - ContactsInteractorInput

extension ContactsInteractor: ContactsInteractorInput {
    func setup(with output: ContactsInteractorOutput) {
        self.output = output
        fetchContacts()
    }

    func save(contact: Contact) {
        let saveOperation = repository.saveOperation {
            [contact]
        } _: {
            []
        }
        saveOperation.completionBlock = { [weak self] in
            let result = Result { try saveOperation.extractNoCancellableResultData() }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.fetchContacts()
                case let .failure(error):
                    self?.output?.didReceiveError(error)
                }
            }
        }
        operationQueue.addOperation(saveOperation)
    }
}

private extension ContactsInteractor {
    func recentHistory() -> CompoundOperationWrapper<AssetTransactionPageData?>? {
        guard case let .token(chainAsset) = source,
              let address = wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress() else {
            return nil
        }
        return historyOperationFactory.fetchTransactionHistoryOperation(
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            address: address,
            filters: [
                WalletTransactionHistoryFilter(type: .transfer, selected: true),
                WalletTransactionHistoryFilter(type: .other, selected: false),
                WalletTransactionHistoryFilter(type: .reward, selected: false)
            ],
            pagination: Pagination(count: Constants.recentTransfersCount)
        )
    }

    func fetchContacts() {
        let load = UUID()
        currentLoad = load
        let chainId = source.chain.chainId
        let saved = repository.fetchAllOperation(with: RepositoryFetchOptions())
        let history = recentHistory()
        let merge = ClosureOperation<([Contact], [ContactType])> {
            let contacts = try saved.extractNoCancellableResultData().filter { $0.chainId == chainId }
            // Recent peers are optional. The saved address book also works offline.
            let page = try? history?.targetOperation.extractNoCancellableResultData()
            var seen = Set<String>()
            let recent = page?.transactions.compactMap { transaction -> ContactType? in
                guard let address = transaction.peerName?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !address.isEmpty, seen.insert(address).inserted else { return nil }
                if let contact = contacts.first(where: { $0.address == address }) {
                    return .saved(contact)
                }
                return .unsaved(address)
            }
            return (contacts, recent ?? [])
        }
        merge.completionBlock = { [weak self] in
            let result = Result { try merge.extractNoCancellableResultData() }
            DispatchQueue.main.async {
                guard let self, self.currentLoad == load else { return }
                switch result {
                case let .success((contacts, recent)):
                    self.output?.didReceive(savedContacts: contacts, recentContacts: recent)
                case let .failure(error):
                    self.output?.didReceiveError(error)
                }
            }
        }
        merge.addDependency(saved)
        if let history {
            merge.addDependency(history.targetOperation)
            operationQueue.addOperations(history.allOperations, waitUntilFinished: false)
        }
        operationQueue.addOperations([saved, merge], waitUntilFinished: false)
    }
}
