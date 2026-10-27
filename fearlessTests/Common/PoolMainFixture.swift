import BigInt
import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

final class PoolMainFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-main", symbol: "POOL", precision: 2)
    let other = SendPresenterFixture.chainAsset(chainId: "other-pool", symbol: "NEXT", precision: 3)
    let wallet = AccountGenerator.generateMetaAccount()
    let operations = PoolMainOperations()
    let storage = PoolOperationStorage()
    let manager = PoolMainManager()
    let reward = PoolMainReward()
    let era = RewardEraService()
    let countdown = PoolMainCountdown()
    let subscriptions = PoolMainBalanceProbe()
    let serviceFactory = PoolMainServiceFactory()
    let local = RelaySubscriptionFactorySpy()
    let accountFactory = PoolMainAccountFactory()
    let accountUpdating = PoolMainUpdating()
    let poolUpdating = PoolMainUpdating()
    let remote = PoolMainRemote()
    let minimum = BalanceMinimumProbe()
    let output = PoolMainOutput()
    let preferences = InMemorySettingsManager()
    let eventCenter = EventCenter()
    let selected: SelectedWalletSettings
    let settings: StakingAssetSettings
    let registry: PoolOperationRegistry
    var interactor: StakingPoolMainInteractor!
    let failure = NSError(domain: "pool-main-contract", code: 71)
    let account: Data
    init(start: Bool = true, useStorage: Bool = false) throws {
        account = try XCTUnwrap(wallet.substrateAccountId)
        let facade = UserDataStorageTestFacade()
        selected = SelectedWalletSettings(storageFacade: facade, operationQueue: OperationQueue())
        settings = StakingAssetSettings(
            storageFacade: facade,
            settings: preferences,
            operationQueue: OperationQueue(),
            wallet: wallet
        )
        registry = PoolOperationRegistry(runtime: try PoolOperationRuntime())
        try select(wallet)
        subscriptions.retainHandlers = false
        let factory: StakingPoolOperationFactoryProtocol = useStorage
            ? StakingPoolOperationFactory(
                chainAsset: asset,
                storageRequestFactory: storage,
                chainRegistry: registry
            )
            : operations
        interactor = StakingPoolMainInteractor(
            accountInfoSubscriptionAdapter: subscriptions, selectedWalletSettings: selected,
            settings: settings, stakingPoolOperationFactory: factory,
            rewardCalculationService: reward, chainAsset: asset, wallet: wallet,
            operationManager: manager, stakingServiceFactory: serviceFactory,
            logger: nil, commonSettings: preferences, eraValidatorService: era,
            chainRegistry: registry, eraCountdownOperationFactory: countdown, eventCenter: eventCenter,
            stakingLocalSubscriptionFactory: local, poolStakingAccountUpdatingService: poolUpdating,
            accountOperationFactory: accountFactory, existentialDepositService: minimum,
            validatorOperationFactory: ValidatorOperationFactoryProtocolStub(),
            stakingAccountUpdatingService: accountUpdating, stakingRemoteSubscriptionService: remote
        )
        if start { interactor.setup(with: output) }
    }

    func select(_ wallet: MetaAccountModel) throws {
        let done = XCTestExpectation(description: "selected wallet stored")
        var failure: Error?
        selected.save(value: wallet, runningCompletionIn: nil) { result in
            if case let .failure(error) = result { failure = error }; done.fulfill()
        }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
        if let failure { throw failure }
    }

    func flush() {
        let done = XCTestExpectation(description: "queued main output delivered")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }

    func execute() { manager.execute(); flush(); manager.execute(); flush() }
    func member(pool: UInt32 = 17) throws -> StakingPoolMember {
        let json = """
        {"poolId":"\(pool)","points":"1234","lastRecordedRewardCounter":"19","unbondingEras":[]}
        """
        return try JSONDecoder().decode(StakingPoolMember.self, from: Data(json.utf8))
    }

    func failureCount(_ kind: String) -> Int {
        output.errors.filter {
            switch $0 {
            case .balanceError: return kind == "balance"
            case .stakeInfoError: return kind == "member"
            case .poolRewardsError: return kind == "rewards"
            case .nominationError: return kind == "nomination"
            case .eraStakersInfoError: return kind == "era"
            default: return false
            }
        }.count
    }
}
