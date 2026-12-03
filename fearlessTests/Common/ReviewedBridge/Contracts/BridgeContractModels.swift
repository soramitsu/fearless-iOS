import BigInt
import Foundation
import SSFModels
import XCTest
@testable import fearless

enum BridgeContractModels {
    static let account = Data(repeating: 0x31, count: 32)

    static func definition(
        _ predicate: (ReviewedXcmRouteDefinition) -> Bool = { $0.originSymbol == "DOT" }
    ) throws -> ReviewedXcmRouteDefinition {
        try XCTUnwrap((ReviewedXcmRouteRegistry.routes + ReviewedXcmRouteRegistry.retiredRoutes).first(where: predicate))
    }

    static func replacing(
        _ original: ReviewedXcmRouteDefinition,
        call: ReviewedCrossChainRuntimeCall? = nil,
        asset: ReviewedCrossChainRuntimeAssetDescriptor? = nil,
        network: ReviewedCrossChainSubNetwork? = nil,
        recipient: ReviewedCrossChainRecipientDescriptor? = nil
    ) -> ReviewedXcmRouteDefinition {
        let old = original.execution
        return ReviewedXcmRouteDefinition(
            originChainId: original.originChainId, originAssetId: original.originAssetId,
            xcmAssetId: original.xcmAssetId, originSymbol: original.originSymbol,
            originPrecision: original.originPrecision, destinationChainIds: original.destinationChainIds,
            minimumDisplay: original.minimumDisplay, feeDisplay: original.feeDisplay,
            estimatedTimeDisplay: original.estimatedTimeDisplay, warnings: original.warnings,
            execution: .init(
                runtimeCall: call ?? old.runtimeCall, asset: asset ?? old.asset,
                destinationChainId: old.destinationChainId, network: network ?? old.network,
                recipient: recipient ?? old.recipient, minimumAmount: old.minimumAmount,
                callIndex: old.callIndex, destinationAsset: old.destinationAsset, destinationFee: old.destinationFee
            )
        )
    }

    static func arguments(
        _ definition: ReviewedXcmRouteDefinition,
        account: Data = BridgeContractModels.account,
        amount: BigUInt = 123
    ) throws -> [String: Any] {
        let capture = BridgeCallCapture()
        let capability = ReviewedCrossChainRuntimeCapability(
            moduleName: "ResolvedBridge", callName: "burn", specVersion: 7,
            callIndex: definition.execution.callIndex ?? .init(palletIndex: 1, callIndex: 0)
        )
        let builder = try ReviewedCrossChainCallBuilder().builder(
            definition: definition, capability: capability, destinationAccountId: account, amount: amount
        )
        XCTAssertTrue(capture.calls.isEmpty, "Building a closure must not encode or submit an extrinsic")
        _ = try builder(capture)
        XCTAssertEqual(capture.modules, ["ResolvedBridge"])
        XCTAssertEqual(capture.calls, ["burn"])
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(capture.arguments.first)) as? [String: Any])
    }

    static func wallet(hasAccount: Bool = true) -> MetaAccountModel {
        let id = hasAccount ? account : nil
        return MetaAccountModel(
            metaId: "synthetic-bridge-wallet", name: "Synthetic bridge wallet",
            substrateAccountId: id, substrateCryptoType: 0, substratePublicKey: id,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func token(_ definition: ReviewedXcmRouteDefinition, utility: Bool = false) -> AssetModel {
        let currency: String?
        switch definition.execution.asset {
        case let .soraAsset(value), let .liberlandAsset(value): currency = value
        case .liberlandNativeLLD: currency = nil
        }
        return AssetModel(
            id: definition.originAssetId, name: "Synthetic reviewed asset", symbol: definition.originSymbol,
            precision: definition.originPrecision, currencyId: currency, isUtility: utility, isNative: utility
        )
    }

    static func fee(_ id: String = "bridge-fee") -> AssetModel {
        AssetModel(id: id, name: "Synthetic fee", symbol: "FEE", precision: 12, isUtility: true, isNative: true)
    }

    static func chain(_ definition: ReviewedXcmRouteDefinition, assets: [AssetModel]) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: definition.originChainId, paraId: nil,
            name: "Synthetic bridge origin", assets: Set(assets), xcm: nil, nodes: [],
            addressPrefix: 69, icon: nil, iosMinAppVersion: nil, identityChain: nil
        )
    }
}
