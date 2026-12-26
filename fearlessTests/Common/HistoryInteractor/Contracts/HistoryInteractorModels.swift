import Foundation
import SSFModels
import XCTest
@testable import fearless

enum HistoryInteractorFailure: Error {
    case cacheRead, cacheRefresh, page, dependency, sourceNotCompleted
}

enum HistoryInteractorModels {
    static func chainAsset(_ identifier: String = "history-contract", assetId: String = "0") throws -> ChainAsset {
        let asset = AssetModel(
            id: assetId, name: "Synthetic asset", symbol: "SYN", precision: 2,
            isUtility: true, isNative: true, type: .normal
        )
        let url = try XCTUnwrap(URL(string: "https://history.invalid/\(identifier)"))
        let history = try XCTUnwrap(ChainModel.BlockExplorer(type: "subsquid", url: url))
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: identifier, paraId: nil, name: "Synthetic history",
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: .init(history: history), iosMinAppVersion: nil, identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    static func wallet(_ marker: UInt8 = 1, hasAccount: Bool = true) -> MetaAccountModel {
        let account = hasAccount ? Data(repeating: marker, count: 32) : nil
        return MetaAccountModel(
            metaId: "history-wallet-\(marker)", name: "Synthetic history wallet",
            substrateAccountId: account, substrateCryptoType: 0, substratePublicKey: account,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func page(_ identifiers: [String], next: String? = nil) -> AssetTransactionPageData {
        AssetTransactionPageData(
            transactions: identifiers.map { identifier in
                AssetTransactionData(
                    transactionId: identifier, status: .commited, assetId: "0", peerId: "synthetic-peer",
                    peerFirstName: nil, peerLastName: nil, peerName: nil, details: "Synthetic transfer",
                    amount: .init(value: 1), fees: [], timestamp: 100, type: "TRANSFER", reason: nil, context: nil
                )
            },
            context: next.map { ["cursor": $0] }
        )
    }

    static func filters(_ type: WalletTransactionHistoryFilter.HistoryFilterType) -> [FilterSet] {
        [FilterSet(title: "Synthetic filters", items: [WalletTransactionHistoryFilter(type: type, selected: true)])]
    }
}
