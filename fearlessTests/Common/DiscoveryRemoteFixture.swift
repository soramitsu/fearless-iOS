import BigInt
import SSFModels
import XCTest
@testable import fearless

final class DiscoveryRemoteFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset = DiscoveryPipelineFixture.asset("remote-" + UUID().uuidString)
    let defaults: UserDefaults
    let remote: DiscoveryRemoteProbe
    private let suite: String

    init(
        failure: Error? = nil,
        cached: BigUInt? = nil,
        amount: BigUInt = 100,
        waitForCancellation: (() -> Void)? = nil
    ) throws {
        suite = "DiscoveryRemoteContract." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        remote = DiscoveryRemoteProbe(
            failure: failure,
            cached: cached,
            amount: amount,
            waitForCancellation: waitForCancellation
        )
    }

    deinit { defaults.removePersistentDomain(forName: suite) }
    func scan(_ chains: [ChainModel]? = nil, includeTestnets: Bool = false) async -> AssetDiscoveryScanResult {
        await AssetDiscoveryServiceAdapter(accountInfoRemote: remote, userDefaults: defaults).scan(
            wallet: wallet, chains: chains ?? [asset.chain], includeTestnets: includeTestnets,
            trigger: .pullToRefresh
        )
    }

    var state: NetworkScanState {
        NetworkScanStateStore.state(for: asset.chain, walletId: wallet.metaId, userDefaults: defaults)
    }
}

final class DiscoveryRemoteProbe: AccountInfoRemoteService, AccountInfoLastKnownBalanceProviding {
    let failure: Error?
    let cached: BigUInt?
    let amount: BigUInt
    let waitForCancellation: (() -> Void)?
    private let lock = NSLock()
    private var requested: [String] = []
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return requested }
    init(failure: Error?, cached: BigUInt?, amount: BigUInt, waitForCancellation: (() -> Void)?) {
        self.failure = failure; self.cached = cached; self.amount = amount
        self.waitForCancellation = waitForCancellation
    }

    private func record(_ chain: ChainModel) {
        lock.lock(); requested.append(chain.chainId); lock.unlock()
    }

    func fetchAccountInfos(
        for chain: ChainModel, wallet _: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        record(chain)
        if let waitForCancellation {
            waitForCancellation()
            try await Task.sleep(nanoseconds: 30_000_000_000)
        }
        if let failure { throw failure }
        return balances(chain, amount: amount)
    }

    func fetchAccountInfo(for _: ChainAsset, wallet _: MetaAccountModel) async throws -> AccountInfo? {
        if let failure { throw failure }; return AccountInfo(ethBalance: amount)
    }

    func lastKnownAccountInfos(for chain: ChainModel, wallet _: MetaAccountModel) -> [ChainAssetId: AccountInfo?] {
        guard let cached else { return [:] }; return balances(chain, amount: cached)
    }

    private func balances(_ chain: ChainModel, amount: BigUInt) -> [ChainAssetId: AccountInfo?] {
        Dictionary(uniqueKeysWithValues: chain.chainAssets.map {
            ($0.chainAssetId, Optional(AccountInfo(ethBalance: amount)))
        })
    }
}
