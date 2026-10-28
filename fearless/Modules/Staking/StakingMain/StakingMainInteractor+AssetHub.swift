import Foundation
import RobinHood
import SSFRuntimeCodingService
import SSFUtils

extension StakingMainInteractor {
    func accountNetworkStakingInfo(
        _ base: CompoundOperationWrapper<NetworkStakingInfo>,
        chainId: String,
        runtime: RuntimeCodingServiceProtocol
    ) throws -> CompoundOperationWrapper<NetworkStakingInfo> {
        guard AssetHubStakingRoute.staking(on: chainId) != nil else { return base }
        guard let accountId = selectedAccount?.accountId else { throw PersistentValueSettingsError.missingValue }
        guard let connection = chainRegistry.getConnection(for: chainId) else {
            throw ChainRegistryError.connectionUnavailable
        }
        let clock = StakingRuntimeClock(
            runtime: { [chainRegistry] in chainRegistry.getRuntimeProvider(for: $0) },
            connection: { [chainRegistry] in chainRegistry.getConnection(for: $0) }
        )
        let factory = AssetHubUnbondingOperationFactory(
            storage: StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: operationManager),
            duration: StakingDurationOperationFactory(clock: clock)
        )
        let duration = factory.create(accountId: accountId, runtime: runtime, connection: connection)
        return factory.applying(duration: duration, to: base)
    }
}
