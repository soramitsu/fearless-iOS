import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class PoolMainOperations: StakingPoolOperationFactoryProtocol {
    var failure: Error?
    var member: StakingPoolMember?
    var pool: StakingPool?
    var rewards: StakingPoolRewards?
    var pending: BigUInt? = 19
    var requests: [(String, Data?)] = []
    var operations: [String: [Operation]] = [:]
    var failures: [String: Error] = [:]
    var poolIds: [String] = []
    func wrapper<T>(_ kind: String, _ value: T, account: Data? = nil) -> CompoundOperationWrapper<T> {
        requests.append((kind, account))
        let error = failures[kind] ?? failure
        let operation = ClosureOperation<T> { if let error { throw error }; return value }
        operations[kind, default: []].append(operation)
        return CompoundOperationWrapper(targetOperation: operation)
    }

    func fetchBondedPoolsOperation() -> CompoundOperationWrapper<[StakingPool]> { wrapper("pools", []) }
    func fetchPoolMetadataOperation(poolId: String) -> CompoundOperationWrapper<String?> {
        wrapper("metadata", poolId)
    }

    func fetchMinJoinBondOperation() -> CompoundOperationWrapper<BigUInt?> { wrapper("join", 200) }
    func fetchMinCreateBondOperation() -> CompoundOperationWrapper<BigUInt?> { wrapper("create", 500) }
    func fetchStakingPoolMembers(accountId: Data) -> CompoundOperationWrapper<StakingPoolMember?> {
        wrapper("member", member, account: accountId)
    }

    func fetchMaxStakingPoolsCount() -> CompoundOperationWrapper<UInt32?> { wrapper("maxPools", 30) }
    func fetchMaxPoolMembers() -> CompoundOperationWrapper<UInt32?> { wrapper("maxMembers", 70) }
    func fetchCounterForBondedPools() -> CompoundOperationWrapper<UInt32?> { wrapper("count", 11) }
    func fetchMaxPoolMembersPerPool() -> CompoundOperationWrapper<UInt32?> { wrapper("perPool", 9) }
    func fetchBondedPoolOperation(poolId: String) -> CompoundOperationWrapper<StakingPool?> {
        poolIds.append(poolId); return wrapper("pool", pool)
    }

    func fetchPoolRewardsOperation(poolId: String) -> CompoundOperationWrapper<StakingPoolRewards?> {
        poolIds.append(poolId); return wrapper("rewards", rewards)
    }

    func fetchLastPoolId() -> CompoundOperationWrapper<UInt32?> { wrapper("last", 17) }
    func fetchPendingRewards(accountId: Data) -> CompoundOperationWrapper<BigUInt?> {
        wrapper("pending", pending, account: accountId)
    }
}

final class PoolMainManager: OperationManagerProtocol {
    var batches: [[Operation]] = []
    private var completed = Set<ObjectIdentifier>()
    func enqueue(operations: [Operation], in _: OperationMode) { batches.append(operations) }
    func execute() {
        let operations = batches.flatMap { $0 }.filter { completed.insert(ObjectIdentifier($0)).inserted }
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        let completions = DispatchGroup()
        for operation in operations {
            completions.enter()
            let callback = operation.completionBlock
            operation.completionBlock = { callback?(); completions.leave() }
        }
        queue.addOperations(operations, waitUntilFinished: true)
        XCTAssertEqual(completions.wait(timeout: .now() + 2), .success)
    }

    func finish<T>(_ operation: BaseOperation<T>, result: Result<T, Error>) {
        operation.result = result
        let callback = operation.completionBlock
        operation.completionBlock = nil
        callback?()
    }
}
