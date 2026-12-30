import BigInt
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class BalanceInteractorFixture {
    let data = BalanceInfoFixture()
    let adapter = BalanceSubscriptionProbe()
    let provider = BalanceDependenciesProbe()
    let manager = BalanceOperationProbe()
    let output = BalanceInteractorOutputProbe()
    let interactor: BalanceInfoInteractor

    init() {
        interactor = BalanceInfoInteractor(
            balanceInfoType: .chainAsset(wallet: data.wallet, chainAsset: data.asset),
            walletBalanceSubscriptionAdapter: adapter, operationManager: manager,
            storageRequestFactory: StorageRequestFactory(
                remoteFactory: StorageKeyFactory(),
                operationManager: manager
            ),
            dependencyContainer: provider
        )
        interactor.setup(with: output)
    }

    func replace(_ type: BalanceInfoType? = nil) {
        interactor.balanceInfoType = type ?? .chainAsset(wallet: data.wallet, chainAsset: data.asset)
        interactor.fetchBalanceInfo()
    }

    func completeLocks(_ index: Int, result: Result<BalanceLocks?, Error> = .success([])) throws {
        let operation = try XCTUnwrap(manager.batches[index].last as? BaseOperation<BalanceLocks?>)
        operation.result = result
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        completion()
    }
}

final class BalanceDependenciesProbe: BalanceInfoDependencyPreparing {
    let minimum = BalanceMinimumProbe()
    var requestedAssets: [ChainAsset] = []
    var available = true
    func prepareDepencies(chainAsset: ChainAsset) -> BalanceInfoDependencies? {
        requestedAssets.append(chainAsset)
        guard available else { return nil }
        return BalanceInfoDependencies(
            connection: MockConnection(), runtimeService: BalanceRuntimeProbe(),
            existentialDepositService: minimum, accountInfoFetching: SendAccountFetchingProbe(),
            balanceLocksFetcher: nil
        )
    }
}

final class BalanceMinimumProbe: ExistentialDepositServiceProtocol {
    var completions: [(Result<BigUInt, Error>) -> Void] = []
    func fetchExistentialDeposit(
        chainAsset _: ChainAsset,
        completion: @escaping (Result<BigUInt, Error>) -> Void
    ) {
        completions.append(completion)
    }
}

final class BalanceOperationProbe: OperationManagerProtocol {
    var batches: [[Operation]] = []
    func enqueue(operations: [Operation], in _: OperationMode) {
        batches.append(operations)
    }
}

final class BalanceRuntimeProbe: RuntimeCodingServiceProtocol {
    var snapshot: RuntimeSnapshot? {
        nil
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation { throw URLError(.resourceUnavailable) }
    }

    func fetchCoderFactory() async throws
        -> RuntimeCoderFactoryProtocol {
        throw URLError(.resourceUnavailable)
    }

    func fetchCoderFactoryOperation(
        with _: TimeInterval,
        closure _: RuntimeMetadataClosure?
    ) -> BaseOperation<RuntimeCoderFactoryProtocol> {
        fetchCoderFactoryOperation()
    }
}

final class BalanceInteractorOutputProbe: BalanceInfoInteractorOutput {
    var balances: [WalletBalancesResult] = []
    var minimums: [Result<BigUInt, Error>] = []
    var locks: [Result<BalanceLocks?, Error>] = []
    var balanceOnMain: ((Bool) -> Void)?
    func didReceiveWalletBalancesResult(_ result: WalletBalancesResult) {
        balances.append(result)
        balanceOnMain?(Thread.isMainThread)
    }

    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) {
        minimums.append(result)
    }

    func didReceiveBalanceLocks(result: Result<BalanceLocks?, Error>) {
        locks.append(result)
    }
}

final class BalanceSubscriptionProbe: WalletBalanceSubscriptionAdapterProtocol {
    var listeners: [WalletBalanceSubscriptionListener] = []
    weak var latest: WalletBalanceSubscriptionListener?
    var modes: [String] = []
    var unsubscribed: [ObjectIdentifier] = []
    var retainListeners = true

    func subscribeWalletBalance(wallet _: MetaAccountModel, listener: WalletBalanceSubscriptionListener) {
        record(listener, mode: "wallet")
    }

    func subscribeWalletsBalances(listener: WalletBalanceSubscriptionListener) {
        record(listener, mode: "wallets")
    }

    func subscribeChainAssetBalance(
        wallet _: MetaAccountModel,
        chainAsset _: ChainAsset,
        listener: WalletBalanceSubscriptionListener
    ) {
        record(listener, mode: "asset")
    }

    func subscribeChainAssetsBalance(
        chainAssets _: [ChainAsset],
        wallet _: MetaAccountModel,
        listener: WalletBalanceSubscriptionListener
    ) {
        record(listener, mode: "assets")
    }

    func subscribeNetworkManagementBalance(
        wallet _: MetaAccountModel,
        listener: WalletBalanceSubscriptionListener
    ) {
        record(listener, mode: "network")
    }

    func unsubscribe(listener: WalletBalanceSubscriptionListener) {
        unsubscribed.append(ObjectIdentifier(listener))
    }

    private func record(_ listener: WalletBalanceSubscriptionListener, mode: String) {
        modes.append(mode)
        latest = listener
        if retainListeners {
            listeners.append(listener)
        }
    }
}
