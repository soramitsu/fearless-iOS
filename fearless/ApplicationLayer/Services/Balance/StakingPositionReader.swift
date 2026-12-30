import BigInt
import Foundation
import SSFModels
import SSFUtils

protocol StakingPositionReading {
    func stakingPosition(for accountId: AccountId) async throws -> StakingLocks
    func nominationPoolPosition(for accountId: AccountId) async throws -> StakingLocks
}

/// Reads what an account has staked from the chain that holds the stake. `BalanceLocksFetching` answers for the balance
/// screens and only for relay chains and SORA; DOT and KSM stakes moved to the Asset Hubs.
struct StakingPositionReader: StakingPositionReading {
    private let storage: StorageRequestPerformer
    private let chainAsset: ChainAsset
    private let pendingPoolRewards: (AccountId) async throws -> BigUInt?

    init(
        storage: StorageRequestPerformer,
        chainAsset: ChainAsset,
        pendingPoolRewards: @escaping (AccountId) async throws -> BigUInt?
    ) {
        self.storage = storage
        self.chainAsset = chainAsset
        self.pendingPoolRewards = pendingPoolRewards
    }

    init?(chainAsset: ChainAsset, chainRegistry: ChainRegistryProtocol = ChainRegistryFacade.sharedRegistry) {
        let chainId = chainAsset.chain.chainId
        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId),
              let connection = chainRegistry.getConnection(for: chainId) else {
            return nil
        }
        let poolFactory = StakingPoolOperationFactory(
            chainAsset: chainAsset,
            storageRequestFactory: StorageRequestFactory(
                remoteFactory: StorageKeyFactory(),
                operationManager: OperationManagerFacade.sharedManager
            ),
            chainRegistry: chainRegistry
        )
        self.init(
            storage: StorageRequestPerformerDefault(runtimeService: runtimeService, connection: connection),
            chainAsset: chainAsset,
            pendingPoolRewards: { accountId in
                let request = poolFactory.fetchPendingRewards(accountId: accountId)
                return try await withCheckedThrowingContinuation { continuation in
                    request.targetOperation.completionBlock = {
                        continuation.resume(with: Result { try request.targetOperation.extractNoCancellableResultData() })
                    }
                    OperationManagerFacade.sharedManager.enqueue(operations: request.allOperations, in: .transient)
                }
            }
        )
    }

    static func readsStaking(of asset: AssetModel, on chain: ChainModel) -> Bool {
        guard AssetHubStakingRoute.offersStaking(asset, on: chain) else { return false }
        return chain.hasStakingRewardHistory || chain.isSora || chain.isTernoa ||
            AssetHubStakingRoute.staking(on: chain.chainId) != nil
    }

    static func readsNominationPools(on chain: ChainModel) -> Bool {
        chain.options?.contains(.poolStaking) == true || AssetHubStakingRoute.staking(on: chain.chainId) != nil
    }

    func stakingPosition(for accountId: AccountId) async throws -> StakingLocks {
        guard let ledger = try await ledger(for: accountId) else { return .empty }

        let era = try await ledger.unlocking.isEmpty ? 0 : unlockingEra()
        return StakingLocks(
            staked: decimal(ledger.active),
            unstaking: decimal(ledger.unbondings(inEra: era).map(\.value).reduce(0, +)),
            redeemable: decimal(ledger.redeemable(inEra: era)),
            claimable: nil
        )
    }

    func nominationPoolPosition(for accountId: AccountId) async throws -> StakingLocks {
        let member: StakingPoolMember? = try await storage.performSingle(
            NominationPoolsPoolMembersRequest(accountId: accountId)
        )
        guard let member else { return .empty }

        let era = try await unlockingEra()
        // The stake is worth showing even when the reward call fails, so that failure only leaves the reward out.
        let claimable = try? await pendingPoolRewards(accountId)
        return StakingLocks(
            staked: decimal(member.points),
            unstaking: decimal(member.unbondings(inEra: era).map(\.value).reduce(0, +)),
            redeemable: decimal(member.redeemable(inEra: era)),
            claimable: claimable.map(decimal)
        )
    }

    /// A ledger is stored under the controller. Older stakes may have a controller that is another account.
    private func ledger(for accountId: AccountId) async throws -> StakingLedger? {
        if let own: StakingLedger = try await storage.performSingle(StakingLedgerRequest(accountId: accountId)) {
            return own
        }
        let controller: StoredAccountId? = try await storage.performSingle(
            StakingControllerRequest(accountId: accountId)
        )
        guard let controller = controller?.value, controller != accountId else { return nil }
        return try await storage.performSingle(StakingLedgerRequest(accountId: controller))
    }

    /// Asset Hub plans the next era early, so its `CurrentEra` runs ahead there and would call funds withdrawable an
    /// era too soon. Its runtime releases them by the active era; the other chains release them by the current one.
    private func unlockingEra() async throws -> EraIndex {
        let era: EraIndex?
        if AssetHubStakingRoute.staking(on: chainAsset.chain.chainId) != nil {
            let active: ActiveEraInfo? = try await storage.performSingle(StakingActiveEraRequest())
            era = active?.index
        } else {
            let current: StringScaleMapper<EraIndex>? = try await storage.performSingle(StakingCurrentEraRequest())
            era = current?.value
        }
        guard let era else { throw BalanceLocksFetchingError.noDataFound }
        return era
    }

    private func decimal(_ value: BigUInt) -> Decimal {
        Decimal.fromSubstrateAmount(value, precision: Int16(chainAsset.asset.precision)).or(.zero)
    }
}

/// Runtimes name account types differently, so an account decodes as bytes or as a hex string.
private struct StoredAccountId: Decodable {
    let value: AccountId

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try (try? container.decode(Data.self)) ?? Data(hexStringSSF: container.decode(String.self))
    }
}

private extension StakingLocks {
    static let empty = StakingLocks(staked: .zero, unstaking: .zero, redeemable: .zero, claimable: nil)
}
