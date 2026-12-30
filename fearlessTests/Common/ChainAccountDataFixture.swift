import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class ChainAccountDataFixture {
    let wallet: MetaAccountModel
    let asset: ChainAsset
    let manager = BalanceOperationProbe()
    let dependencies = ChainAccountDataDependencies()
    let adapter = BalanceSubscriptionProbe()
    let catalog = StakingMainCatalog()
    let exports = ChainAccountExportProbe()
    let output = ChainAccountDataOutput()
    let registry = ChainRegistryProtocolStub()
    let events = DiscoveryEventProbe()
    let interactor: ChainAccountInteractor

    init(
        wallet: MetaAccountModel = AccountGenerator.generateMetaAccount(),
        asset: ChainAsset = SendPresenterFixture.chainAsset(chainId: "chain-account-data", symbol: "TOK", precision: 2),
        remote: AccountInfoRemoteService = SendRemoteBalanceProbe()
    ) {
        self.wallet = wallet
        self.asset = asset
        let cache = BalanceRepositoryCacheWrapper(
            logger: EraPagingLogger(),
            repository: AnyDataProviderRepository(AccountFetchingRepository()),
            operationManager: manager
        )
        interactor = ChainAccountInteractor(
            wallet: wallet,
            chainAsset: asset,
            operationManager: manager,
            eventCenter: events,
            repository: AnyDataProviderRepository(WalletAccountLookupRepository()),
            availableExportOptionsProvider: exports,
            chainAssetFetching: catalog,
            storageRequestFactory: StorageRequestFactory(
                remoteFactory: StorageKeyFactory(),
                operationManager: manager
            ),
            walletBalanceSubscriptionAdapter: adapter,
            ethRemoteBalanceFetching: EthereumRemoteBalanceFetching(
                chainRegistry: registry,
                repositoryWrapper: cache
            ),
            chainRegistry: registry,
            accountInfoRemoteService: remote,
            dependencyContainer: dependencies
        )
        interactor.presenter = output
    }

    func start() { interactor.setup() }
    func select(_ wallet: MetaAccountModel) {
        interactor.processSelectedAccountChanged(event: SelectedAccountChanged(account: wallet))
    }

    func flush() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}
