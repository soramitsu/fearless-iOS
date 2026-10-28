import BigInt
import Foundation

enum DemeterConstants {
    static let moduleName = "DemeterFarmingPlatform"
    static let blocksPerYear = Decimal(5_256_000)
    static let fixedPrecision: UInt16 = 18
}

struct DemeterPoolIdentity: Hashable {
    let baseAssetId: String
    let poolAssetId: String
    let rewardAssetId: String
    let isFarm: Bool
}

struct DemeterPool: Equatable {
    let identity: DemeterPoolIdentity
    let multiplier: String
    let depositFee: String
    let isCore: Bool
    let totalTokensInPool: String
    let rewards: String
    let rewardsToBeDistributed: String
    let isRemoved: Bool
}

struct DemeterRewardToken: Equatable {
    let assetId: String
    let farmsTotalMultiplier: String
    let stakingTotalMultiplier: String
    let tokenPerBlock: String
    let farmsAllocation: String
    let stakingAllocation: String
}

struct DemeterAccountPosition: Equatable {
    let identity: DemeterPoolIdentity
    let pooledTokens: String
    let rewards: String

    var isActive: Bool {
        (BigUInt(pooledTokens, radix: 10) ?? .zero) > .zero ||
            (BigUInt(rewards, radix: 10) ?? .zero) > .zero
    }
}

struct DemeterRuntimeCapabilities: Equatable {
    let palletAvailable: Bool
    let storage: Set<String>
    let calls: Set<String>

    private func normalized(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "_", with: "")
    }

    func hasStorage(_ name: String) -> Bool {
        storage.contains { normalized($0) == normalized(name) }
    }

    func hasCall(_ name: String) -> Bool {
        calls.contains { normalized($0) == normalized(name) }
    }

    func resolvedCallName(_ name: String) -> String? {
        calls.first { normalized($0) == normalized(name) }
    }

    var canBrowse: Bool {
        palletAvailable && hasStorage("Pools") && hasStorage("TokenInfos")
    }

    var canMutate: Bool {
        hasCall("deposit") && hasCall("withdraw") && hasCall("getRewards")
    }

    var unavailableReason: String? {
        if !palletAvailable { return "The connected SORA runtime does not expose Demeter Farming." }
        if !canBrowse { return "Demeter pool storage is unavailable on this SORA runtime." }
        if !canMutate { return "Pool discovery is available, but this runtime cannot deposit, withdraw, or claim." }
        return nil
    }
}

struct DemeterSnapshot {
    let pools: [DemeterPool]
    let rewardTokens: [String: DemeterRewardToken]
    let positions: [DemeterAccountPosition]
    let capabilities: DemeterRuntimeCapabilities
}

protocol DemeterRuntimeSnapshotProviding {
    func snapshot() async throws -> DemeterSnapshot
}
