import RobinHood
import SoraFoundation
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ContactsTests: XCTestCase {
    private let repository = RemoteContractRepository<Contact>()
    private let output = ContactResults()
    private let history = ContactHistory()
    private let queue = OperationQueue()
    private let alice = Contact(name: "Alice", address: "known", chainId: "Alpha")
    private let asset = SelectAssetContractFixture.asset()

    private func makeInteractor(token: Bool = false) -> ContactsInteractor {
        ContactsInteractor(
            repository: AnyDataProviderRepository(repository),
            operationQueue: queue,
            historyOperationFactory: history,
            wallet: AccountGenerator.generateMetaAccount(),
            source: token ? .token(chainAsset: asset) : .nft(chain: asset.chain)
        )
    }

    private func nextResult(_ action: () -> Void) async {
        let ready = expectation(description: "Contact list or error")
        output.onResult = { ready.fulfill() }
        action()
        await fulfillment(of: [ready], timeout: 4)
        output.onResult = nil
    }

    func testMixedCaseInitialsProduceOneOrderedSectionPerLetter() {
        let factory = AddressBookViewModelFactory()
        let contacts = [
            Contact(name: "bob", address: "b", chainId: "Alpha"),
            Contact(name: "anna", address: "a2", chainId: "Alpha"),
            alice,
            Contact(name: "  Aaron ", address: "a0", chainId: "Alpha")
        ]
        let sections = factory.buildCellViewModels(
            savedContacts: contacts,
            recentContacts: [.unsaved("recent")],
            cellsDelegate: output,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(sections.dropFirst().map(\.name), ["A", "B"])
        XCTAssertEqual(
            sections.flatMap { $0.cellViewModels.map(\.contactType.address) },
            ["recent", "a0", "known", "a2", "b"]
        )
    }

    func testRecentContactsRetainHistoryOrderAndSkipEmptyPeers() async {
        repository.seed([alice, Contact(name: "Other chain", address: "last", chainId: "Beta")])
        history.peers = ["newest", "known", "newest", " ", "last", "", "known"]
        let interactor = makeInteractor(token: true)
        await nextResult { interactor.setup(with: output) }
        XCTAssertEqual(output.saved, [[alice]])
        XCTAssertEqual(output.recent.map(\.address), ["newest", "known", "last"])
        XCTAssertEqual(output.recent.compactMap { peer -> String? in
            if case let .saved(contact) = peer {
                return contact.name
            }
            return nil
        }, ["Alice"])
    }

    func testReadFailureDoesNotMasqueradeAsEmptyAddressBook() async {
        repository.readError = ContactIssue.read
        let interactor = makeInteractor()
        await nextResult { interactor.setup(with: output) }
        XCTAssertEqual(output.issues, [.read])
        XCTAssertTrue(output.saved.isEmpty)
        repository.readError = nil
        repository.seed([alice])
        await nextResult { interactor.setup(with: output) }
        XCTAssertEqual(output.saved, [[alice]])
    }

    func testTokenReadFailureReportsTheStorageError() async {
        repository.readError = ContactIssue.read
        let interactor = makeInteractor(token: true)
        await nextResult { interactor.setup(with: output) }
        XCTAssertEqual(output.issues, [.read])
        XCTAssertTrue(output.saved.isEmpty)
    }

    func testOfflineHistoryStillShowsSavedContacts() async {
        history.offline = true
        repository.seed([alice])
        let interactor = makeInteractor(token: true)
        await nextResult { interactor.setup(with: output) }
        XCTAssertEqual(output.saved, [[alice]])
        XCTAssertTrue(output.issues.isEmpty)
        XCTAssertTrue(output.recent.isEmpty)
    }

    func testFailedSaveReportsErrorAndAllowsRetry() async {
        let interactor = makeInteractor()
        await nextResult { interactor.setup(with: output) }
        repository.writeError = ContactIssue.write
        await nextResult { interactor.save(contact: alice) }
        XCTAssertEqual(output.issues, [.write])
        XCTAssertEqual(output.saved.count, 1)
        repository.writeError = nil
        await nextResult { interactor.save(contact: alice) }
        XCTAssertEqual(repository.writeCount, 1)
        XCTAssertEqual(output.saved, [[], [alice]])
    }

    func testSupersededLoadCannotPublishToTheNewObserver() async {
        queue.isSuspended = true
        let interactor = makeInteractor(token: true)
        let previous = ContactResults()
        history.peers = ["old"]
        interactor.setup(with: previous)
        history.peers = ["current"]
        interactor.setup(with: output)
        let finished = expectation(description: "Both loads drained")
        queue.addBarrierBlock {
            DispatchQueue.main.async { finished.fulfill() }
        }
        queue.isSuspended = false
        await fulfillment(of: [finished], timeout: 4)
        withExtendedLifetime(interactor) {
            XCTAssertTrue(previous.saved.isEmpty)
            XCTAssertEqual(output.saved.count, 1)
            XCTAssertEqual(output.recent.map(\.address), ["current"])
        }
    }
}

private enum ContactIssue: Error {
    case read, write, offline
}

private final class ContactResults: ContactsInteractorOutput, ContactTableCellModelDelegate {
    var saved: [[Contact]] = []
    var recent: [ContactType] = []
    var issues: [ContactIssue] = []
    var onResult: (() -> Void)?

    func didReceive(savedContacts: [Contact], recentContacts: [ContactType]) {
        XCTAssertTrue(Thread.isMainThread)
        saved.append(savedContacts)
        recent = recentContacts
        onResult?()
    }

    func didReceiveError(_ error: Error) {
        XCTAssertTrue(Thread.isMainThread)
        if let issue = error as? ContactIssue {
            issues.append(issue)
        }
        onResult?()
    }

    func addContact(address _: String) {}
}

private final class ContactHistory: HistoryOperationFactoryProtocol {
    var peers: [String] = []
    var offline = false

    func fetchTransactionHistoryOperation(
        asset _: AssetModel,
        chain _: ChainModel,
        address _: String,
        filters _: [WalletTransactionHistoryFilter],
        pagination _: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        let transactions = peers.map { peer in
            AssetTransactionData(
                transactionId: UUID().uuidString, status: .commited, assetId: "asset", peerId: peer,
                peerFirstName: nil, peerLastName: nil, peerName: peer, details: "", amount: AmountDecimal(value: 1),
                fees: [], timestamp: 0, type: "TRANSFER", reason: nil, context: nil
            )
        }
        let operation = ClosureOperation<AssetTransactionPageData?> { [offline] in
            if offline {
                throw ContactIssue.offline
            }
            return AssetTransactionPageData(transactions: transactions)
        }
        return CompoundOperationWrapper(targetOperation: operation)
    }
}
