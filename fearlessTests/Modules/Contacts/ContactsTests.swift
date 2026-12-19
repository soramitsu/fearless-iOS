import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ContactsTests: XCTestCase {
    func testTokenWithoutHistoryLoadsOnlySavedContactsForTheSelectedChain() throws {
        let asset = AssetModel(id: "bsx", name: "Basilisk", symbol: "BSX", precision: 12, isUtility: true, isNative: true)
        let chain = ChainModel(rank: nil, disabled: false, chainId: "basilisk", parentId: "kusama",
                               paraId: "2090", name: "Basilisk", assets: [asset], xcm: nil, nodes: [],
                               addressPrefix: 10, icon: nil, iosMinAppVersion: nil, identityChain: nil)
        let local = Contact(name: "Alice", address: "first", chainId: chain.chainId)
        let other = Contact(name: "Bob", address: "second", chainId: "different-chain")
        let mapper = CodableCoreDataMapper<Contact, fearless.CDContact>(entityIdentifierFieldName: "address")
        let repository = SubstrateStorageTestFacade().createRepository(
            filter: nil,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(mapper)
        )
        let queue = OperationQueue()
        let save = repository.saveOperation({ [local, other] }, { [] })
        queue.addOperations([save], waitUntilFinished: true)
        try XCTUnwrap(save.result).get()

        let interactor = ContactsInteractor(
            repository: AnyDataProviderRepository(repository),
            operationQueue: queue,
            historyOperationFactory: nil,
            wallet: AccountGenerator.generateMetaAccount(),
            source: .token(chainAsset: ChainAsset(chain: chain, asset: asset))
        )
        let output = SavedContactsOutput()
        interactor.setup(with: output)
        wait(for: [output.loaded], timeout: 3)
        XCTAssertEqual(output.contacts, [local])
    }
}

private final class SavedContactsOutput: ContactsInteractorOutput {
    let loaded = XCTestExpectation(description: "local contacts")
    var contacts: [Contact] = []

    func didReceive(savedContacts: [Contact], recentContacts: [ContactType]) {
        contacts = savedContacts
        XCTAssertTrue(recentContacts.isEmpty)
        loaded.fulfill()
    }

    func didReceiveError(_ error: Error) {
        XCTFail(String(describing: error))
        loaded.fulfill()
    }
}
