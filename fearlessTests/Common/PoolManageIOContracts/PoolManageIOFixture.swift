import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class PoolManageIOFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-management-io", symbol: "POOL", precision: 2)
    let other = SendPresenterFixture.chainAsset(chainId: "other-pool-io", symbol: "NEXT", precision: 3)
    let wallet: MetaAccountModel
    let operations = PoolMainOperations()
    let manager = PoolMainManager()
    let era = RewardEraService()
    let countdown = PoolMainCountdown()
    let local = RelaySubscriptionFactorySpy()
    let accountFactory = PoolMainAccountFactory()
    let duration = RewardDurationFactory()
    let minimum = BalanceMinimumProbe()
    let validators = PoolManageIOValidators()
    let output = PoolManageIOOutput()
    let runtime: StakingConstantRuntime
    let registry: PoolOperationRegistry
    let walletLocal: WalletLocalSubscriptionProbe
    let adapter: AccountInfoSubscriptionAdapter
    var interactor: StakingPoolManagementInteractor?
    let failure = NSError(domain: "pool-management-io", code: 73)
    var account: Data { PoolManageIOModels.account }

    init(hasAccount: Bool = true, start: Bool = true) throws {
        wallet = PoolManageIOModels.wallet(hasAccount: hasAccount)
        runtime = try StakingConstantRuntime()
        registry = PoolOperationRegistry(runtime: try PoolOperationRuntime())
        walletLocal = try WalletLocalSubscriptionProbe()
        adapter = AccountInfoSubscriptionAdapter(
            walletLocalSubscriptionFactory: walletLocal,
            selectedMetaAccount: wallet
        )
        interactor = StakingPoolManagementInteractor(
            stakingPoolOperationFactory: operations, chainAsset: asset, wallet: wallet,
            eraValidatorService: era, operationManager: manager, chainRegistry: registry,
            eraCountdownOperationFactory: countdown, stakingLocalSubscriptionFactory: local,
            accountInfoSubscriptionAdapter: adapter, stakingDurationOperationFactory: duration,
            runtimeService: runtime, accountOperationFactory: accountFactory,
            existentialDepositService: minimum, validatorOperationFactory: validators
        )
        if start { setup() }
    }

    deinit {
        adapter.reset()
        manager.batches.flatMap { $0 }.forEach { $0.cancel()
            $0.completionBlock = nil
        }
    }

    func setup() {
        let registered = XCTestExpectation(description: "real balance provider observer registered")
        walletLocal.observable.onRegistered = { registered.fulfill() }
        interactor?.setup(with: output)
        if wallet.fetch(for: asset.chain.accountRequest()) != nil {
            XCTAssertEqual(XCTWaiter.wait(for: [registered], timeout: 2), .completed)
            walletLocal.queue.sync {}
            flush()
        }
        walletLocal.observable.onRegistered = nil
    }

    func flush() {
        let done = XCTestExpectation(description: "pool management main delivery drained")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }

    func execute() { manager.execute()
        flush()
        manager.execute()
        flush()
    }

    func member(_ result: Result<StakingPoolMember?, Error>, account: Data? = nil, chain: String? = nil) {
        interactor?.handlePoolMember(
            result: result,
            accountId: account ?? self.account,
            chainId: chain ?? asset.chain.chainId
        )
    }

    func finishPool(_ index: Int, _ result: Result<StakingPool?, Error>) throws {
        let operations = operations.operations["pool", default: []]
        let operation = try XCTUnwrap(operations[index] as? BaseOperation<StakingPool?>)
        manager.finish(operation, result: result)
        flush()
    }

    func finishRewards(_ index: Int, _ result: Result<StakingPoolRewards?, Error>) throws {
        let operations = operations.operations["rewards", default: []]
        let operation = try XCTUnwrap(operations[index] as? BaseOperation<StakingPoolRewards?>)
        manager.finish(operation, result: result)
        flush()
    }
}
