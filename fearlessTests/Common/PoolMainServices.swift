import BigInt
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class PoolMainReward: RewardCalculatorServiceProtocol {
    var setups = 0
    var fetches = 0
    var failure: Error?
    let engine = RewardEngineFixture.portion()
    var operations: [BaseOperation<RewardCalculatorEngineProtocol>] = []
    func setup() { setups += 1 }
    func throttle() {}
    func fetchCalculatorOperation() -> BaseOperation<RewardCalculatorEngineProtocol> {
        fetches += 1
        let error = failure; let engine = engine
        let operation = ClosureOperation<RewardCalculatorEngineProtocol> {
            if let error { throw error }; return engine
        }
        operations.append(operation); return operation
    }
}

final class PoolMainCountdown: EraCountdownOperationFactoryProtocol {
    var failure: Error?
    var operations: [BaseOperation<EraCountdown>] = []
    static var value: EraCountdown {
        EraCountdown(
            activeEra: 3,
            currentEra: 4,
            eraLength: 6,
            sessionLength: 10,
            activeEraStartSessionIndex: 0,
            currentSessionIndex: 2,
            currentSlot: 25,
            genesisSlot: 0,
            blockCreationTime: 6000,
            createdAtDate: Date()
        )
    }

    func fetchCountdownOperationWrapper(
        for _: JSONRPCEngine, runtimeService _: RuntimeCodingServiceProtocol
    ) -> CompoundOperationWrapper<EraCountdown> {
        let error = failure
        let operation = ClosureOperation<EraCountdown> { if let error { throw error }; return Self.value }
        operations.append(operation); return CompoundOperationWrapper(targetOperation: operation)
    }
}

final class PoolMainAccountFactory: AccountOperationFactoryProtocol {
    var failure: Error?
    var accounts: [Data] = []
    var operations: [BaseOperation<AccountInfo?>] = []
    func createGenisisHashOperation() -> BaseOperation<String> { ClosureOperation { "genesis" } }
    func createBlockHashOperation(_: UInt32) -> BaseOperation<String> { ClosureOperation { "block" } }
    func createAccountInfoFetchOperation(_ accountId: Data) -> CompoundOperationWrapper<AccountInfo?> {
        accounts.append(accountId)
        let error = failure
        let operation = ClosureOperation<AccountInfo?> {
            if let error { throw error }; return AccountInfo(ethBalance: 321)
        }
        operations.append(operation); return CompoundOperationWrapper(targetOperation: operation)
    }
}

final class PoolMainUpdating: StakingAccountUpdatingServiceProtocol,
    PoolStakingAccountUpdatingServiceProtocol {
    var accounts: [Data] = []
    var chains: [String] = []
    var clears = 0
    var failure: Error?
    func setupSubscription(
        for accountId: Data, chainAsset: ChainAsset, chainFormat _: fearless.ChainFormat,
        stakingType _: StakingType
    ) throws {
        accounts.append(accountId); chains.append(chainAsset.chain.chainId)
        if let failure { throw failure }
    }

    func clearSubscription() { clears += 1 }
}

final class PoolMainRemote: StakingRemoteSubscriptionServiceProtocol {
    struct Entry { let id: UUID; let chain: String }
    var attaches: [Entry] = []
    var detaches: [Entry] = []
    func attachToGlobalData(
        for chainId: String, queue _: DispatchQueue?, closure _: RemoteSubscriptionClosure?,
        stakingType _: StakingType?
    ) -> UUID? {
        let id = UUID(); attaches.append(Entry(id: id, chain: chainId)); return id
    }

    func detachFromGlobalData(
        for id: UUID, chainId: String, queue _: DispatchQueue?, closure _: RemoteSubscriptionClosure?,
        stakingType _: StakingType?
    ) { detaches.append(Entry(id: id, chain: chainId)) }
}
