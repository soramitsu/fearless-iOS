import RobinHood
import SoraKeystore
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class StakingMainFixture {
    let asset = StakingMainFixture.makeAsset()
    let other = StakingMainFixture.makeAsset(chainId: "staking-next", symbol: "NEXT")
    let wallet = AccountGenerator.generateMetaAccount()
    let stashAccount = Data(repeating: 17, count: 32)
    let manager = PoolMainManager()
    let reward = PoolMainReward()
    let era = StakingMainEra()
    let network = StakingMainNetwork()
    let countdown = PoolMainCountdown()
    let balance = PoolMainBalanceProbe()
    let services = PoolMainServiceFactory()
    let local = RelaySubscriptionFactorySpy()
    let parachainLocal = StakingMainParachainLocal()
    let updating = PoolMainUpdating()
    let remote = PoolMainRemote()
    let application = StakingMainApplication()
    let catalog = StakingMainCatalog()
    let output = StakingMainOutput()
    let preferences = InMemorySettingsManager()
    let eventCenter = EventCenter()
    let selected: SelectedWalletSettings
    let settings: StakingAssetSettings
    let shared: StakingSharedState
    let controllers: StakingMainControllerFactory
    let registry: ParachainOperationRegistry
    let collators: ParachainOperationFixture
    var interactor: StakingMainInteractor!
    let failure = NSError(domain: "staking-main-contract", code: 71)

    init(hasRuntime: Bool = false, hasWallet: Bool = true, hasAsset: Bool = true) throws {
        let facade = UserDataStorageTestFacade()
        controllers = StakingMainControllerFactory(storage: facade, manager: manager)
        selected = SelectedWalletSettings(storageFacade: facade, operationQueue: OperationQueue())
        settings = StakingAssetSettings(
            storageFacade: facade, settings: preferences, operationQueue: OperationQueue(), wallet: wallet
        )
        selected.applySetupResult(.success(hasWallet ? wallet : nil))
        settings.applySetupResult(.success(hasAsset ? asset : nil))
        shared = StakingSharedState(
            settings: settings, eraValidatorService: era, rewardCalculationService: reward,
            relaychainStakingLocalSubscriptionFactory: local,
            stakingAnalyticsLocalSubscriptionFactory: StakingAnalyticsLocalSubscriptionFactoryStub(),
            parachainStakingLocalSubscriptionFactory: parachainLocal
        )
        collators = try ParachainOperationFixture()
        registry = collators.registry; registry.hasRuntime = hasRuntime
        interactor = StakingMainInteractor(
            selectedWalletSettings: selected, sharedState: shared, chainRegistry: registry,
            stakingRemoteSubscriptionService: remote, stakingAccountUpdatingService: updating,
            accountInfoSubscriptionAdapter: balance, stakingServiceFactory: services,
            accountProviderFactory: controllers,
            eventCenter: eventCenter, operationManager: manager, applicationHandler: application,
            eraCountdownOperationFactory: countdown, commonSettings: preferences,
            collatorOperationFactory: collators.factory, chainAssetFetching: catalog
        )
        interactor.presenter = output
        interactor.setupSelectedAccountAndChainAsset()
        interactor.changeActiveState(true)
        interactor.eraInfoOperationFactory = network
    }

    static func makeAsset(
        chainId: String = "staking-main",
        symbol: String = "STAKE",
        name: String? = nil,
        assetId: String = "0"
    ) -> ChainAsset {
        let token = AssetModel(
            id: assetId, name: symbol, symbol: symbol, precision: 2, icon: nil, currencyId: nil,
            existentialDeposit: nil, color: nil, isUtility: true, isNative: true,
            staking: .relayChain, purchaseProviders: nil, type: nil, ethereumType: nil,
            priceProvider: nil, coingeckoPriceId: nil
        )
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: chainId, paraId: nil, name: name ?? chainId,
            assets: [token], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        return ChainAsset(chain: chain, asset: token)
    }

    func account() throws -> Data { try XCTUnwrap(wallet.substrateAccountId) }
    func address() throws -> String { try AddressFactory.address(for: account(), chain: asset.chain) }
    func select(_ wallet: MetaAccountModel) {
        selected.applySetupResult(.success(wallet))
        interactor.processSelectedAccountChanged(event: SelectedAccountChanged(account: wallet))
    }

    func flush() {
        let done = XCTestExpectation(description: "queued staking output delivered")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }

    func finish<T>(_ operation: BaseOperation<T>, _ result: Result<T, Error>) {
        manager.finish(operation, result: result); flush()
    }

    func stash() throws -> StashItem {
        StashItem(stash: try AddressFactory.address(for: stashAccount, chain: asset.chain), controller: try address())
    }
}
