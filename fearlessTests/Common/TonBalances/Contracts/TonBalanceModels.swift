import Foundation
import SSFModels
import TonSwift
@testable import fearless

enum TonBalanceModels {
    static let account = Data(repeating: 0x11, count: 32)
    static let rawAccount = "0:" + String(repeating: "11", count: 32)
    static let tokenRoot = "0:" + String(repeating: "22", count: 32)
    static let ownerWallet = "0:" + String(repeating: "33", count: 32)
    static let otherTokenRoot = "0:" + String(repeating: "44", count: 32)
    static let otherWallet = "0:" + String(repeating: "55", count: 32)

    static func native() -> AssetModel {
        AssetModel(
            id: "TON",
            name: "Synthetic TON",
            symbol: "TON",
            precision: 9,
            isUtility: true,
            isNative: true,
            type: .normal
        )
    }

    static func jetton(_ id: String = tokenRoot) -> AssetModel {
        AssetModel(
            id: id,
            name: "Curated synthetic Jetton",
            symbol: "SAME",
            precision: 9,
            currencyId: id,
            isUtility: false,
            isNative: false,
            type: .xcm
        )
    }

    static func chain(
        assets: [AssetModel],
        id: String = "ton:mainnet",
        host: String = "ton-balance.invalid"
    ) throws -> ChainModel {
        let url = try requireURL("https://" + host)
        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: id,
            paraId: nil,
            name: "Synthetic TON",
            assets: Set(assets),
            xcm: nil,
            nodes: [.init(url: url, name: "Fixture", apikey: nil)],
            addressPrefix: 0,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    static func wallet(
        chainId: String = "ton:mainnet",
        account: Data? = account,
        currency: Currency = .defaultCurrency()
    ) -> MetaAccountModel {
        let accounts: Set<ChainAccountModel> = account.map {
            [ChainAccountModel(
                chainId: chainId,
                accountId: $0,
                publicKey: Data(repeating: 0x66, count: 32),
                cryptoType: 0,
                ethereumBased: false
            )]
        } ?? []
        return MetaAccountModel(
            metaId: "synthetic-ton-balance-wallet",
            name: "Synthetic balance wallet",
            substrateAccountId: nil,
            substrateCryptoType: 0,
            substratePublicKey: nil,
            ethereumAddress: nil,
            ethereumPublicKey: nil,
            chainAccounts: accounts,
            assetKeysOrder: nil,
            canExportEthereumMnemonic: false,
            unusedChainIds: nil,
            selectedCurrency: currency,
            networkManagmentFilter: nil,
            assetsVisibility: [],
            hasBackup: false,
            favouriteChainIds: []
        )
    }

    static func accountJSON(balance: Int64 = 100, address: String = rawAccount) -> [String: Any] {
        ["address": address, "balance": balance, "last_activity": 0, "status": "active",
         "get_methods": [], "is_wallet": true]
    }

    static func rates(prices: [String: Double] = ["USD": 2.5], changes: [String: String] = ["USD": "−1.5%"])
        -> [String: Any] {
        ["prices": prices, "diff_24h": changes]
    }

    static func jettonJSON(
        tokenRoot: String = tokenRoot,
        wallet: String = ownerWallet,
        balance: String = "42",
        decimals: Int = 9,
        verification: String = "whitelist"
    ) -> [String: Any] {
        ["balance": balance, "price": rates(),
         "wallet_address": ["address": wallet, "is_scam": false, "is_wallet": true],
         "jetton": ["address": tokenRoot, "name": "Indexer synthetic Jetton", "symbol": "SAME",
                    "decimals": decimals, "image": "https://image.invalid/token.png", "verification": verification]]
    }

    static func requireURL(_ value: String) throws -> URL {
        guard let url = URL(string: value) else { throw URLError(.badURL) }
        return url
    }
}
