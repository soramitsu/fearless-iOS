import XCTest
@testable import fearless
import SSFModels
import BigInt
import Cuckoo
import SoraFoundation
import RobinHood

class ChainSelectionTests: XCTestCase {
    func testSuccessfullSelection() {
        // given

        let chains = (0..<10).map { index in
            ChainModelGenerator.generateChain(
                generatingAssets: 2,
                addressPrefix: UInt16(index),
                hasCrowdloans: true
            )
        }
        let chainAccounts = Set(chains.map { chain in
            ChainAccountModel(
                chainId: chain.chainId,
                accountId: Data.random(of: 32)!,
                publicKey: Data.random(of: 32)!,
                cryptoType: 0,
                ethereumBased: false
            )
        })
        let selectedAccount = AccountGenerator.generateMetaAccount(with: chainAccounts)

        let view = MockChainSelectionViewProtocol()
        let wireframe = MockChainSelectionWireframeProtocol()

        let storageFacade = SubstrateStorageTestFacade()
        let repository = ChainRepositoryFactory(storageFacade: storageFacade).createRepository(
            for: nil,
            sortDescriptors: [NSSortDescriptor.chainsByAddressPrefix]
        )
        let operationQueue = OperationQueue()

        let saveChainsOperation = repository.saveOperation( { chains }, { [] })
        operationQueue.addOperations([saveChainsOperation], waitUntilFinished: true)

        let walletLocalSubscriptionFactory = WalletLocalSubscriptionFactoryStub()

        let adapter = MockAccountInfoSubscriptionAdapter()
        let interactor = ChainSelectionInteractor(
            selectedMetaAccount: selectedAccount,
            repository: AnyDataProviderRepository(repository),
            accountInfoSubscriptionAdapter: adapter,
            operationQueue: operationQueue,
            showBalances: true,
            chainModels: chains
        )
    
        let presenter = ChainSelectionPresenter(
            interactor: interactor,
            wireframe: wireframe,
            selectedChainId: chains.first!.chainId,
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(),
            includeAllNetworksCell: true,
            showBalances: true,
            selectedMetaAccount: selectedAccount,
            localizationManager: LocalizationManager.shared
        )

        presenter.view = view
        interactor.presenter = presenter

        // when

        let loadingExpectation = XCTestExpectation()

        stub(view) { stub in
            stub.isSetup.get.thenReturn(false, true)
            stub.didReload().then {
                if presenter.numberOfItems == chains.count + 1 {
                    loadingExpectation.fulfill()
                }
            }
        }

        let completionExpectation = XCTestExpectation()

        stub(wireframe) { stub in
            stub.complete(on: any(), selecting: any()).then { (_, chain) in
                XCTAssertEqual(chains.first, chain)
                completionExpectation.fulfill()
            }
        }

        presenter.setup()

        // then

        wait(for: [loadingExpectation], timeout: 10)

        // when

        presenter.selectItem(at: 1)

        // then

        wait(for: [completionExpectation], timeout: 10)
    }

    func testDisabledChainsAreNotOffered() {
        // given

        let chains = (0..<4).map { index in
            ChainModelGenerator.generateChain(
                generatingAssets: 2,
                addressPrefix: UInt16(index),
                hasCrowdloans: true
            )
        }
        let offered = Array(chains.prefix(2))
        let snapshot = offered + chains.suffix(2).map { $0.replacingDisabled(true) }
        let selectedAccount = Self.wallet(withAccountsOn: chains)

        let view = MockChainSelectionViewProtocol()
        let wireframe = MockChainSelectionWireframeProtocol()

        let repository = ChainRepositoryFactory(storageFacade: SubstrateStorageTestFacade()).createRepository()
        let interactor = ChainSelectionInteractor(
            selectedMetaAccount: selectedAccount,
            repository: AnyDataProviderRepository(repository),
            accountInfoSubscriptionAdapter: MockAccountInfoSubscriptionAdapter(),
            operationQueue: OperationQueue(),
            showBalances: true,
            chainModels: snapshot
        )

        let presenter = ChainSelectionPresenter(
            interactor: interactor,
            wireframe: wireframe,
            selectedChainId: nil,
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(),
            includeAllNetworksCell: false,
            showBalances: true,
            selectedMetaAccount: selectedAccount,
            localizationManager: LocalizationManager.shared
        )

        presenter.view = view
        interactor.presenter = presenter

        let reloaded = XCTestExpectation()
        reloaded.assertForOverFulfill = false

        stub(view) { stub in
            stub.isSetup.get.thenReturn(false, true)
            stub.didReload().then {
                reloaded.fulfill()
            }
        }

        // when

        presenter.setup()

        // then

        wait(for: [reloaded], timeout: 10)
        XCTAssertEqual(presenter.numberOfItems, offered.count)
    }

    private static func wallet(withAccountsOn chains: [ChainModel]) -> MetaAccountModel {
        let chainAccounts = Set(chains.map { chain in
            ChainAccountModel(
                chainId: chain.chainId,
                accountId: Data.random(of: 32)!,
                publicKey: Data.random(of: 32)!,
                cryptoType: 0,
                ethereumBased: false
            )
        })
        return AccountGenerator.generateMetaAccount(with: chainAccounts)
    }
}
