@testable import fearless
import BigInt
import RobinHood
import SSFModels
import SSFUtils
import XCTest

final class AccountFetchingFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let repository = AccountFetchingRepository()
    let registry: AccountFetchingRegistry
    let queue = OperationQueue()
    let service: AccountInfoFetching
    var error: NSError { NSError(domain: "account fetch fixture", code: 73) }

    init(realRuntime: Bool = false) throws {
        registry = AccountFetchingRegistry(runtime: try AccountFetchingRuntime(realRuntime: realRuntime))
        queue.maxConcurrentOperationCount = 1
        service = AccountInfoFetching(
            accountInfoRepository: AnyDataProviderRepository(repository),
            chainRegistry: registry,
            operationQueue: queue
        )
    }

    static func assets(types: [SubstrateAssetType?], ethereum: Bool = false, sora: Bool = false) -> [ChainAsset] {
        let assets = types.enumerated().map { index, type in
            AssetModel(
                id: String(index),
                name: "Asset-\(index)",
                symbol: "TOKEN\(index)",
                precision: 2,
                icon: nil,
                currencyId: String(index + 1),
                existentialDeposit: nil,
                color: nil,
                isUtility: index == 0,
                isNative: index == 0,
                staking: nil,
                purchaseProviders: nil,
                type: type,
                ethereumType: nil,
                priceProvider: nil,
                coingeckoPriceId: nil
            )
        }
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "fetch-fixture",
            paraId: nil,
            name: sora ? "Sora Mainnet" : "Fixture",
            assets: Set(assets),
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            options: ethereum ? [.ethereum] : nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return assets.map { ChainAsset(chain: chain, asset: $0) }
    }

    func account(for asset: ChainAsset) throws -> Data {
        try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest())?.accountId)
    }

    func key(for asset: ChainAsset) throws -> String {
        try LocalStorageKeyFactory().createFromStoragePath(
            asset.storagePath,
            chainAssetKey: asset.uniqueKey(accountId: account(for: asset))
        )
    }

    func put(_ asset: ChainAsset, json: Any) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: .fragmentsAllowed)
        repository.items.append(AccountInfoStorageWrapper(identifier: try key(for: asset), data: data))
    }

    func putScaleNormal(_ asset: ChainAsset, truncated: Bool = false) throws {
        let factory = registry.runtime.factory
        let entry = try XCTUnwrap(factory.metadata.getStorageMetadata(in: "System", storageName: "Account"))
        let type = try entry.type.typeName(using: factory.metadata.schemaResolver)
        let jsonData = try JSONSerialization.data(withJSONObject: normal)
        let json = try JSONDecoder().decode(JSON.self, from: jsonData)
        let encoder = factory.createEncoder()
        try encoder.append(json: json, type: type)
        let encoded = try encoder.encode()
        repository.items.append(AccountInfoStorageWrapper(
            identifier: try key(for: asset),
            data: truncated ? Data(encoded.prefix(1)) : encoded
        ))
    }

    var normal: [String: Any] {
        ["nonce": "3", "consumers": "4", "providers": "5",
         "data": ["free": "1000", "reserved": "200", "miscFrozen": "30", "feeFrozen": "40"]]
    }

    var orml: [String: Any] { ["free": "1000", "reserved": "200", "frozen": "40"] }
    var equilibrium: [String: Any] {
        ["nonce": "0", "consumers": "0", "providers": "1", "sufficients": "0",
         "data": ["V0", ["balance": [["1", ["Positive", "1000"]], ["2", ["Positive", "2000"]]]]]]
    }

    var assetAccount: [String: Any] { ["balance": "1000", "isFrozen": false, "reason": ["Consumer"]] }
}
