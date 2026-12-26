import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ChainAccountDataDependencies: BalanceInfoDependencyPreparing {
    let minimum = BalanceMinimumProbe()
    let account = ChainAccountDataFetcher()
    var assets: [ChainAsset] = []
    var available = true
    var locks: BalanceLocksFetching?
    func prepareDepencies(chainAsset: ChainAsset) -> BalanceInfoDependencies? {
        assets.append(chainAsset)
        guard available else { return nil }
        return BalanceInfoDependencies(
            connection: nil,
            runtimeService: nil,
            existentialDepositService: minimum,
            accountInfoFetching: account,
            balanceLocksFetcher: locks
        )
    }
}

final class ChainAccountDataFetcher: AccountInfoFetchingProtocol {
    struct Request {
        let asset: ChainAsset
        let accountId: Data
        let completion: (ChainAsset, AccountInfo?) -> Void
    }

    var requests: [Request] = []
    var synchronousValue: AccountInfo?
    func fetch(
        for chainAsset: ChainAsset,
        accountId: Data,
        completionBlock: @escaping (ChainAsset, AccountInfo?) -> Void
    ) {
        requests.append(Request(asset: chainAsset, accountId: accountId, completion: completionBlock))
        if let synchronousValue { completionBlock(chainAsset, synchronousValue) }
    }

    func fetch(
        for _: [ChainAsset],
        wallet _: MetaAccountModel,
        completionBlock: @escaping ([ChainAsset: AccountInfo?]) -> Void
    ) { completionBlock([:]) }
    func fetch(
        for chainAsset: ChainAsset,
        accountId _: Data
    ) async throws -> (ChainAsset, AccountInfo?) { (chainAsset, nil) }
    func fetch(for _: [ChainAsset], wallet _: MetaAccountModel) async throws -> [ChainAsset: AccountInfo?] { [:] }
    func fetchByUniqKey(
        for _: [ChainAsset],
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetKey: AccountInfo?] { [:] }
    func complete(_ index: Int, raw: BigUInt = 1000) {
        let request = requests[index]
        request.completion(request.asset, AccountInfo(ethBalance: raw))
    }
}

final class ChainAccountExportProbe: AvailableExportOptionsProviderProtocol {
    struct Request {
        let wallet: MetaAccountModel
        let accountId: Data?
        let isEthereum: Bool
    }

    var requests: [Request] = []
    var result: [ExportOption] = [.seed]
    func getAvailableExportOptions(
        for account: MetaAccountModel,
        accountId: Data?,
        isEthereum: Bool
    ) -> [ExportOption] {
        requests.append(Request(wallet: account, accountId: accountId, isEthereum: isEthereum)); return result
    }

    func getAvailableExportOptions(for _: MetaAccountModel, accountId _: Data?) -> [ExportOption] { result }
}

final class ChainAccountDataOutput: ChainAccountInteractorOutputProtocol {
    var exports: [[ExportOption]] = []
    var assets: [ChainAsset] = []
    var catalogs: [[ChainAsset]] = []
    var minimums: [Result<BigUInt, Error>] = []
    var balances: [WalletBalancesResult] = []
    struct Info {
        let asset: ChainAsset
        let accountId: Data
        let info: AccountInfo?
    }

    var infos: [Info] = []
    var wallets: [MetaAccountModel] = []
    var locks: [Decimal?] = []
    var frozen: [Decimal?] = []
    var lockErrors: [Error] = []
    var frozenErrors: [Error] = []
    var order: [String] = []
    var onWallet: (() -> Void)?
    var onAsset: (() -> Void)?
    var onInfo: (() -> Void)?
    var onLocks: ((Decimal?) -> Void)?
    var onFrozen: ((Decimal?) -> Void)?
    var onLockError: (() -> Void)?
    var onFrozenError: (() -> Void)?
    func didReceiveExportOptions(options: [ExportOption]) { exports.append(options) }
    func didUpdate(chainAsset: ChainAsset) { assets.append(chainAsset); onAsset?() }
    func didReceiveBalanceLocks(_ balanceLocks: Decimal?) { locks.append(balanceLocks); onLocks?(balanceLocks) }
    func didReceiveBalanceLocksError(_ error: Error) { lockErrors.append(error); onLockError?() }
    func didReceiveWalletBalancesResult(_ result: WalletBalancesResult) { balances.append(result) }
    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) { minimums.append(result) }
    func didReceive(accountInfo: AccountInfo?, for chainAsset: ChainAsset, accountId: Data) {
        infos.append(Info(asset: chainAsset, accountId: accountId, info: accountInfo)); order
            .append("account"); onInfo?()
    }

    func didReceiveWallet(wallet: MetaAccountModel) { wallets.append(wallet); order.append("wallet"); onWallet?() }
    func didReceive(availableChainAssets: [ChainAsset]) { catalogs.append(availableChainAssets) }
    func didReceiveAssetFrozen(_ value: Decimal?) { frozen.append(value); onFrozen?(value) }
    func didReceiveAssetFrozenError(_ error: Error) { frozenErrors.append(error); onFrozenError?() }
}
