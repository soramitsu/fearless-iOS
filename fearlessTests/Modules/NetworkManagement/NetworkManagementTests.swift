//import XCTest
//@testable import fearless
//import SoraKeystore
//import SoraFoundation
//import IrohaCrypto
//import RobinHood
//import Cuckoo
//
//class NetworkManagementTests: XCTestCase {
//
//    func testInitialSetup() {
//        // given
//
//        let facade = UserDataStorageTestFacade()
//        let settings = InMemorySettingsManager()
//        
//        settings.selectedConnection = ConnectionItem.supportedConnections.first!
//
//        let managedConnections = ConnectionItem.supportedConnections.enumerated().map { (index, item) in
//            return ManagedConnectionItem(title: item.title,
//                                         url: URL(string: item.identifier)!,
//                                         type: item.type,
//                                         order: Int16(index))
//        }
//
//        let mapper = ManagedConnectionItemMapper()
//        let connectionsRepository: CoreDataRepository<ManagedConnectionItem, CDChain> = facade.createRepository(mapper: AnyCoreDataMapper(mapper))
//        let operation = connectionsRepository.saveOperation({ managedConnections }, { [] })
//
//        OperationQueue().addOperations([operation], waitUntilFinished: true)
//
//        let observer: CoreDataContextObservable<ManagedConnectionItem, CDChain> =
//            CoreDataContextObservable(service: facade.databaseService,
//                                                 mapper: AnyCoreDataMapper(mapper),
//                                                 predicate: { _ in true })
//        let repository = facade.createRepository(filter: nil,
//                                                 sortDescriptors: [NSSortDescriptor.connectionsByOrder],
//                                                 mapper: AnyCoreDataMapper(mapper))
//
//        let accountsRepository = AccountRepositoryFactory.createManagedRepository(for: facade)
//
//        let view = MockNetworkManagementViewProtocol()
//        let wireframe = MockNetworkManagementWireframeProtocol()
//
//        let reloadExpectation = XCTestExpectation()
//
//        // selected connection + default connections + custom connections
//        reloadExpectation.expectedFulfillmentCount = 3
//
//        stub(view) { stub in
//            when(stub).isSetup.get.thenReturn(false, true)
//            when(stub).reload().then {
//                reloadExpectation.fulfill()
//            }
//        }
//
//        let eventCenter = MockEventCenterProtocol()
//
//        let completionExpectation = XCTestExpectation()
//
//        stub(eventCenter) { stub in
//            when(stub).add(observer: any(), dispatchIn: any()).thenDoNothing()
//            when(stub).notify(with: any()).then { _ in
//                completionExpectation.fulfill()
//            }
//        }
//
//        let viewModelFactory = ManagedConnectionViewModelFactory()
//        let presenter = NetworkManagementPresenter(localizationManager: LocalizationManager.shared,
//                                                   viewModelFactory: viewModelFactory)
//        let interactor = NetworkManagementInteractor(connectionsRepository: AnyDataProviderRepository(repository),
//                                                     connectionsObservable: AnyDataProviderRepositoryObservable(observer),
//                                                     accountsRepository: AnyDataProviderRepository(accountsRepository),
//                                                     settings: settings,
//                                                     operationManager: OperationManager(),
//                                                     eventCenter: eventCenter)
//
//        presenter.view = view
//        presenter.wireframe = wireframe
//        presenter.interactor = interactor
//        interactor.presenter = presenter
//
//        // when
//
//        presenter.setup()
//
//        // then
//
//        wait(for: [reloadExpectation], timeout: Constants.defaultExpectationDuration)
//
//    }
//}

import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

/// A network filter on a network the catalog withdrew shows every network instead of an empty list, and the
/// network management list never offers a chain the mapper disabled.
final class NetworkManagmentAvailabilityTests: XCTestCase {
    func testAFilterOnAMissingOrDisabledNetworkShowsEveryNetwork() {
        let enabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let disabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2).replacingDisabled(true)
        let chains = [enabled, disabled]

        let kept = NetworkManagmentFilter.offered(.chain(enabled.chainId), chains: chains)
        XCTAssertEqual(kept.identifier, enabled.chainId)
        XCTAssertEqual(NetworkManagmentFilter.offered(.chain(disabled.chainId), chains: chains).identifier, "all")
        XCTAssertEqual(NetworkManagmentFilter.offered(.chain("gone"), chains: chains).identifier, "all")
        XCTAssertEqual(NetworkManagmentFilter.offered(.popular, chains: chains).identifier, "popular")
    }

    func testNetworkManagementLeavesOutChainsTheMapperDisabled() {
        let enabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let disabled = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 2).replacingDisabled(true)
        let factory = RecordingViewModelFactory()
        let presenter = NetworkManagmentPresenter(
            wallet: AccountGenerator.generateMetaAccount(),
            interactor: InertInteractor(),
            router: InertRouter(),
            moduleOutput: nil,
            logger: Logger.shared,
            viewModelFactory: factory,
            contextTag: nil,
            localizationManager: LocalizationManager.shared
        )

        presenter.didReceiveChains(result: .success([enabled, disabled]))

        XCTAssertEqual(factory.chains.map(\.chainId), [enabled.chainId])
    }

    private final class RecordingViewModelFactory: NetworkManagmentViewModelFactory {
        private(set) var chains: [ChainModel] = []

        func createViewModel(
            wallet _: MetaAccountModel,
            chains: [ChainModel],
            selectedFilter _: NetworkManagmentFilter?,
            initialFilter: NetworkManagmentFilter,
            searchText _: String?,
            locale _: Locale
        ) -> NetworkManagmentViewModel {
            self.chains = chains
            return NetworkManagmentViewModel(activeFilter: initialFilter, cells: [])
        }
    }

    private final class InertInteractor: NetworkManagmentInteractorInput {
        func setup(with _: NetworkManagmentInteractorOutput) {}
        func didTapFavoutite(with _: String) {}
        func didSelect(_: String) {}
    }

    private final class InertRouter: NetworkManagmentRouterInput {
        func dismiss(view _: ControllerBackedProtocol?) {}
    }
}
