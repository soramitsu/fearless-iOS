import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RewardDestInteractorFixture {
    let asset: ChainAsset
    let wallet: fearless.MetaAccountModel
    let other = RewardDestSetupFixture.wallet(seed: 2)
    let manager = PoolMainManager()
    let local = RelaySubscriptionFactorySpy()
    let balance = SendSubscriptionsProbe()
    let calculator = PoolMainReward()
    let fee = RewardDestFeeProxy()
    let output = RewardDestInteractorOutput()
    let repository = WalletAccountLookupRepository()
    let failure = NSError(domain: "reward-destination-io", code: 81)
    var interactor: StakingRewardDestSetupInteractor!

    init(hasAccount: Bool = true, sora: Bool = false) {
        asset = StakingMainFixture.makeAsset(chainId: "reward-destination", name: sora ? "Sora Mainnet" : "Relay")
        wallet = RewardDestSetupFixture.wallet(seed: 1, hasAccount: hasAccount)
        balance.retainHandlers = false
        interactor = StakingRewardDestSetupInteractor(
            accountRepository: AnyDataProviderRepository(repository), stakingLocalSubscriptionFactory: local,
            accountInfoSubscriptionAdapter: balance,
            substrateProviderFactory: SubstrateDataProviderFactory(
                facade: SubstrateStorageTestFacade(),
                operationManager: manager
            ),
            calculatorService: calculator, runtimeService: BalanceRuntimeProbe(), operationManager: manager,
            feeProxy: fee, chainAsset: asset, selectedAccount: wallet, connection: MockConnection(),
            callFactory: SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider())
        )
        interactor.presenter = output
    }

    deinit {
        for operation in manager.batches.flatMap({ $0 }) { operation.completionBlock = nil }
    }

    func account(_ wallet: fearless.MetaAccountModel? = nil) throws -> fearless.ChainAccountResponse {
        try XCTUnwrap((wallet ?? self.wallet).fetch(for: asset.chain.accountRequest()))
    }

    func stash(reversed: Bool = false) throws -> StashItem {
        let first = try XCTUnwrap(account().toAddress())
        let second = try XCTUnwrap(account(other).toAddress())
        return StashItem(stash: reversed ? second : first, controller: reversed ? first : second)
    }

    var accountOperations: [BaseOperation<[fearless.MetaAccountModel]>] {
        manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<[fearless.MetaAccountModel]> }
    }

    func bind() throws { interactor.handleStashItem(result: .success(try stash()), for: "observer") }

    func installService() {
        interactor.extrinsicService = ExtrinsicServiceStub(
            dispatchInfo: .success(RuntimeDispatchInfo(feeValue: 1)), txHash: .success("unused")
        )
    }

    func completeAccounts(_ index: Int, result: Result<[fearless.MetaAccountModel], Error>) throws {
        XCTAssertTrue(accountOperations.indices.contains(index))
        let operation = try XCTUnwrap(accountOperations.indices.contains(index) ? accountOperations[index] : nil)
        manager.finish(operation, result: result); flush()
    }

    func flush() {
        let drained = XCTestExpectation(description: "operation callback delivered on main")
        DispatchQueue.main.async { drained.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 2), .completed)
    }
}

final class RewardDestFeeProxy: ExtrinsicFeeProxyProtocol {
    struct Request { let id: String; let builder: ExtrinsicBuilderClosure }
    weak var delegate: ExtrinsicFeeProxyDelegate?
    var requests: [Request] = []
    func estimateFee(
        using _: ExtrinsicServiceProtocol,
        reuseIdentifier: String,
        setupBy closure: @escaping ExtrinsicBuilderClosure
    ) {
        requests.append(Request(id: reuseIdentifier, builder: closure))
    }
}
