import BigInt
import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

/// Shared values and helpers for the Asset Hub staking tests.
enum AssetHubTestSupport {
    static let first = Data(repeating: 1, count: 32)
    static let second = Data(repeating: 2, count: 32)
    static let nominator = Data(repeating: 3, count: 32)

    /// A validator whose only nominator is `nominator`, with 200 of its stake.
    static func validator(
        _ id: Data,
        stake: BigUInt = 300,
        own: BigUInt = 100,
        commission: BigUInt = 200_000_000
    ) throws -> EraValidatorInfo {
        let data = try JSONSerialization.data(withJSONObject: ["who": nominator.base64EncodedString(), "value": "200"])
        let others = try [JSONDecoder().decode(IndividualExposure.self, from: data)]
        return EraValidatorInfo(
            accountId: id,
            exposure: ValidatorExposure(total: stake, own: own, others: others),
            prefs: ValidatorPrefs(commission: commission, blocked: false)
        )
    }

    /// A chain with one native token that stakes as a relay chain asset.
    static func makeAsset(
        chainId: ChainModel.Id,
        parentId: ChainModel.Id? = nil,
        assetId: AssetModel.Id = "0",
        staking: RawStakingType? = .relayChain,
        type: SubstrateAssetType? = nil
    ) -> ChainAsset {
        let token = AssetModel(
            id: assetId,
            name: "STAKE",
            symbol: "STAKE",
            precision: 2,
            isUtility: true,
            isNative: true,
            staking: staking,
            type: type
        )
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: parentId,
            paraId: nil,
            name: chainId,
            assets: [token],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: token)
    }

    static func execute<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let queue = OperationQueue()
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }
}
