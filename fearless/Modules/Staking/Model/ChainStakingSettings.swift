import Foundation
import SSFUtils
import RobinHood
import SSFRuntimeCodingService

protocol ChainStakingSettings {
    var rewardAssetName: String? { get }

    func rewardDestinationArg(accountId: AccountId) -> RewardDestinationArg
    func multiAddress(accountId: AccountId) -> MultiAddress

    func queryItems<T: Decodable>(
        engine: JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: StorageRequestFactoryProtocol
    ) -> CompoundOperationWrapper<[StorageResponse<T>]>

    func queryItems<T: Decodable>(
        engine: JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: AsyncStorageRequestFactory
    ) -> AwaitOperation<[StorageResponse<T>]>
}

struct DefaultRelaychainChainStakingSettings: ChainStakingSettings {
    func queryItems<T: Decodable>(
        engine: SSFUtils.JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: StorageRequestFactoryProtocol
    ) -> RobinHood.CompoundOperationWrapper<[StorageResponse<T>]> {
        requestFactory.queryItems(engine: engine, keyParams: keyParams, factory: factory, storagePath: storagePath)
    }

    func queryItems<T: Decodable>(
        engine: JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: AsyncStorageRequestFactory
    ) -> AwaitOperation<[StorageResponse<T>]> {
        AwaitOperation {
            try await requestFactory.queryItems(
                engine: engine,
                keyParams: keyParams(),
                factory: factory(),
                storagePath: storagePath
            )
        }
    }

    var rewardAssetName: String? {
        nil
    }

    func multiAddress(accountId: AccountId) -> MultiAddress {
        .accoundId(accountId)
    }

    func rewardDestinationArg(accountId: AccountId) -> RewardDestinationArg {
        .account(accountId)
    }
}

struct SoraChainStakingSettings: ChainStakingSettings {
    func queryItems<T: Decodable>(
        engine: SSFUtils.JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: StorageRequestFactoryProtocol
    ) -> RobinHood.CompoundOperationWrapper<[StorageResponse<T>]> {
        requestFactory.queryItems(engine: engine, keyParams: keyParams, factory: factory, storagePath: storagePath)
    }

    func queryItems<T: Decodable>(
        engine: JSONRPCEngine,
        keyParams: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: StorageCodingPath,
        using requestFactory: AsyncStorageRequestFactory
    ) -> AwaitOperation<[StorageResponse<T>]> {
        AwaitOperation {
            try await requestFactory.queryItems(
                engine: engine,
                keyParams: keyParams(),
                factory: factory(),
                storagePath: storagePath
            )
        }
    }

    var rewardAssetName: String? {
        "val"
    }

    func multiAddress(accountId: AccountId) -> MultiAddress {
        .accountTo(accountId)
    }

    func rewardDestinationArg(accountId: AccountId) -> RewardDestinationArg {
        .account(accountId)
    }
}
