import Foundation
import SSFModels
@testable import fearless

enum PoolManageModels {
    static func asset() -> ChainAsset {
        let model = AssetModel(
            id: "0",
            name: "Pool token",
            symbol: "POOL",
            precision: 2,
            isUtility: true,
            isNative: true
        )
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "pool-management-fixture",
            paraId: nil,
            name: "Pool fixture",
            assets: [model],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: model)
    }

    static func wallet() -> MetaAccountModel {
        MetaAccountModel(
            metaId: "pool-management-wallet",
            name: "Fixture wallet",
            substrateAccountId: Data(repeating: 7, count: 32),
            substrateCryptoType: 0,
            substratePublicKey: Data(repeating: 8, count: 32),
            ethereumAddress: nil,
            ethereumPublicKey: nil,
            chainAccounts: [],
            assetKeysOrder: nil,
            canExportEthereumMnemonic: false,
            unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil,
            assetsVisibility: [],
            hasBackup: true,
            favouriteChainIds: []
        )
    }
}
