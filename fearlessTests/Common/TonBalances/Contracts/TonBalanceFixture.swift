import BigInt
import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class TonBalanceFixture {
    let http = TonBalanceHTTP()
    let registry = TonBalanceRegistry()
    let injector = TonBalanceInjector()
    let repository = EthereumBalanceRepository()
    let operations = EthereumBalanceOperations()
    let subject: TonRemoteBalanceFetchingImpl
    let chain: ChainModel
    let wallet: MetaAccountModel
    private let test: XCTestCase
    private let defaultsKeys = ["portfolio.asset.metadata.unverified", "portfolio.asset.metadata.missing",
                                "portfolio.asset.metadata.verified.indexer"]
    private var defaultsBefore: [String: Any] = [:]

    init(
        in test: XCTestCase,
        assets: [AssetModel]? = nil,
        chainId: String = "ton:mainnet",
        account: Data? = TonBalanceModels.account,
        currency: Currency = .defaultCurrency()
    ) throws {
        self.test = test
        chain = try TonBalanceModels.chain(
            assets: assets ?? [TonBalanceModels.native(), TonBalanceModels.jetton()],
            id: chainId
        )
        wallet = TonBalanceModels.wallet(chainId: chainId, account: account, currency: currency)
        registry.factory = TonAPIClientFactory(
            tonAPIURL: try TonBalanceModels.requireURL("https://ton-balance.invalid"),
            token: ""
        )
        subject = TonRemoteBalanceFetchingImpl(
            chainRegistry: registry,
            repositoryWrapper: BalanceRepositoryCacheWrapper(
                logger: EraPagingLogger(),
                repository: AnyDataProviderRepository(repository),
                operationManager: operations
            ),
            jettonInjector: injector,
            sessionConfiguration: http.configuration(),
            reads: TonBalanceReads(pauses: [0, 0])
        )
        for key in defaultsKeys {
            defaultsBefore[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        test.addTeardownBlock { await self.close() }
        try http.set("account", json: TonBalanceModels.accountJSON())
        try http.set("rates", json: ["rates": ["TON": TonBalanceModels.rates()]])
        try http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON()]])
    }

    func asset(_ id: String = "TON") throws -> ChainAsset {
        let asset = try XCTUnwrap(chain.assets.first { $0.id == id })
        return ChainAsset(chain: chain, asset: asset)
    }

    func native() async throws -> AccountInfo? {
        try await subject.fetchAccountInfo(for: asset(), wallet: wallet)
    }

    func jetton(_ id: String = TonBalanceModels.tokenRoot) async throws -> AccountInfo? {
        let acknowledgement = await injector.expectJettons()
        let result = try await subject.fetchAccountInfo(for: asset(id), wallet: wallet)
        await test.fulfillment(of: [acknowledgement], timeout: 3)
        return result
    }

    func all() async throws -> [ChainAssetId: AccountInfo?] {
        let acknowledgement = await injector.expectJettons()
        let result = try await subject.fetchAccountInfos(for: chain, wallet: wallet)
        await test.fulfillment(of: [acknowledgement], timeout: 3)
        return result
    }

    func subset(_ assets: [ChainAsset]) async throws -> [ChainAssetKey: AccountInfo?] {
        let acknowledgement = await injector.expectJettons()
        let result = try await subject.fetchAccountInfos(for: assets, wallet: wallet)
        await test.fulfillment(of: [acknowledgement], timeout: 3)
        return result
    }

    func persisted() async throws -> [String: AccountInfo?] {
        await operations.drain()
        return try repository.rows.reduce(into: [:]) { result, row in
            result[row.identifier] = .some(try JSONDecoder().decode(AccountInfo?.self, from: row.data))
        }
    }

    func key(_ id: String, native: Bool = false, account: Data = TonBalanceModels.account) throws -> String {
        // Independent literal module/storage names and account-qualified identity, not SUT key factories.
        let module = try StorageHasher.twox128.hash(data: Data((native ? "System" : "Tokens").utf8))
        let item = try StorageHasher.twox128.hash(data: Data((native ? "Account" : "Accounts").utf8))
        let identity = "\(id):\(chain.chainId):\(account.toHex())"
        return try StorageHasher.twox256.hash(data: Data(identity.utf8) + module + item).toHex()
    }

    func close() async {
        await operations.drain()
        operations.close()
        http.close()
        for key in defaultsKeys {
            if let value = defaultsBefore[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
