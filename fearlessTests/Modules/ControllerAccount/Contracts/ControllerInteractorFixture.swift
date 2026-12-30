import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ControllerInteractorFixture {
    let asset = StakingMainFixture.makeAsset(chainId: "controller-contract")
    let wallet: fearless.MetaAccountModel
    let other = RewardDestSetupFixture.wallet(seed: 2)
    let manager = PoolMainManager()
    let local = RelaySubscriptionFactorySpy()
    let balance = ControllerBalanceProbe()
    let storage = PoolOperationStorage()
    let runtime: PoolOperationRuntime
    let fee = RewardDestFeeProxy()
    let calls = ControllerCallProbe()
    let output = ControllerInteractorOutput()
    let failure = NSError(domain: "controller-account-contract", code: 27)
    var interactor: ControllerAccountInteractor!

    init(hasAccount: Bool = true) throws {
        wallet = RewardDestSetupFixture.wallet(seed: 1, hasAccount: hasAccount)
        runtime = try PoolOperationRuntime()
        interactor = ControllerAccountInteractor(
            accountInfoSubscriptionAdapter: balance, stakingLocalSubscriptionFactory: local,
            runtimeService: runtime, accountRepository: AnyDataProviderRepository(WalletAccountLookupRepository()),
            operationManager: manager, feeProxy: fee,
            extrinsicService: ExtrinsicServiceStub(dispatchInfo: .success(RuntimeDispatchInfo(feeValue: 1)), txHash: .success("unused")),
            storageRequestFactory: storage, engine: MockConnection(), chainAsset: asset,
            selectedAccount: wallet, callFactory: calls
        )
        interactor.presenter = output
    }

    deinit {
        for operation in manager.batches.flatMap({ $0 }) {
            operation.completionBlock = nil
        }
    }

    func account(_ selected: fearless.MetaAccountModel? = nil) throws -> fearless.ChainAccountResponse {
        try XCTUnwrap((selected ?? wallet).fetch(for: asset.chain.accountRequest()))
    }

    func address(_ selected: fearless.MetaAccountModel? = nil) throws -> String {
        try XCTUnwrap(account(selected).toAddress())
    }

    func stash(reversed: Bool = false) throws -> StashItem {
        try StashItem(stash: address(reversed ? other : wallet), controller: address(reversed ? wallet : other))
    }

    var accountOperations: [BaseOperation<[fearless.MetaAccountModel]>] {
        manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<[fearless.MetaAccountModel]> }
    }

    func bind(reversed: Bool = false) throws {
        try interactor.handleStashItem(result: .success(stash(reversed: reversed)), for: address())
    }

    func completeAccounts(_ index: Int, result: Result<[fearless.MetaAccountModel], Error>) throws {
        let operation = try XCTUnwrap(accountOperations.indices.contains(index) ? accountOperations[index] : nil)
        manager.finish(operation, result: result)
        flush()
    }

    func flush() {
        let delivered = XCTestExpectation(description: "controller account callback delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
    }
}

final class ControllerBalanceProbe: AccountInfoSubscriptionAdapterProtocol {
    var accountIds: [Data] = []
    var assets: [ChainAsset] = []
    weak var handler: AccountInfoSubscriptionAdapterHandler?
    var resetCount = 0
    func subscribe(
        chainAsset: ChainAsset,
        accountId: Data,
        handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        accountIds.append(accountId); assets.append(chainAsset); self.handler = handler
    }

    func subscribe(
        chainsAssets _: [ChainAsset],
        handler _: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        XCTFail("Unexpected bulk subscription")
    }

    func reset() {
        resetCount += 1; handler = nil
    }

    func unsubscribe(chainAsset _: ChainAsset) {
        handler = nil
    }

    func update(wallet _: fearless.MetaAccountModel) {}
}

final class ControllerCallProbe: SubstrateCallFactoryDefault {
    var controllers: [String] = []
    var failure: Error?
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func setController(_ controller: AccountAddress, chainAsset: ChainAsset) throws -> any RuntimeCallable {
        if let failure {
            throw failure
        }
        controllers.append(controller)
        return try super.setController(controller, chainAsset: chainAsset)
    }
}

final class ControllerInteractorOutput: ControllerAccountInteractorOutputProtocol {
    var items: [Result<StashItem?, Error>] = []
    var stashes: [Result<fearless.ChainAccountResponse?, Error>] = []
    var controllers: [Result<fearless.ChainAccountResponse?, Error>] = []
    var accounts: [Result<[fearless.ChainAccountResponse], Error>] = []
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    var balances: [(String, Result<AccountInfo?, Error>)] = []
    var ledgers: [Result<StakingLedger?, Error>] = []
    var callbackThreads: [Bool] = []
    func didReceiveStashItem(result: Result<StashItem?, Error>) {
        items.append(result)
    }

    func didReceiveStashAccount(result: Result<fearless.ChainAccountResponse?, Error>) {
        stashes.append(result)
    }

    func didReceiveControllerAccount(result: Result<fearless.ChainAccountResponse?, Error>) {
        controllers.append(result)
    }

    func didReceiveAccounts(result: Result<[fearless.ChainAccountResponse], Error>) {
        accounts.append(result); callbackThreads.append(Thread.isMainThread)
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        fees.append(result)
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, address: AccountAddress) {
        balances.append((address, result)); callbackThreads.append(Thread.isMainThread)
    }

    func didReceiveStakingLedger(result: Result<StakingLedger?, Error>) {
        ledgers.append(result); callbackThreads.append(Thread.isMainThread)
    }
}
