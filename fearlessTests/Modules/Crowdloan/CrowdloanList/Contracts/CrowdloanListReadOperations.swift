import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class CrowdloanListReadManager: OperationManagerProtocol {
    let queue = OperationQueue()
    let completions = DispatchGroup()
    private let lock = NSLock()
    private var recorded: [[Operation]] = []

    init() {
        queue.maxConcurrentOperationCount = 4
        queue.isSuspended = true
    }

    var batches: [[Operation]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func enqueue(operations: [Operation], in _: OperationMode) {
        lock.lock()
        recorded.append(operations)
        lock.unlock()
        for operation in operations {
            completions.enter()
            let completion = operation.completionBlock
            operation.completionBlock = { [completions] in
                completion?()
                completions.leave()
            }
        }
        queue.addOperations(operations, waitUntilFinished: false)
    }

    deinit {
        queue.cancelAllOperations()
        queue.isSuspended = false
    }
}

final class CrowdloanListReadFactory: CrowdloanOperationFactoryProtocol {
    var projects: Result<[Crowdloan], Error> = .success([])
    var contributions: [TrieOrFundIndex: Result<CrowdloanContribution?, Error>] = [:]
    var leases: Result<[ParachainLeaseInfo], Error> = .success([])
    private let lock = NSLock()
    private var projectOperations: [BaseOperation<[Crowdloan]>] = []
    private var contributionInputs: [(Data, TrieOrFundIndex)] = []
    private var leaseInputs: [[ParaId]] = []

    var requests: [BaseOperation<[Crowdloan]>] {
        lock.lock()
        defer { lock.unlock() }
        return projectOperations
    }

    var requestedContributions: [(Data, TrieOrFundIndex)] {
        lock.lock()
        defer { lock.unlock() }
        return contributionInputs
    }

    var requestedLeases: [[ParaId]] {
        lock.lock()
        defer { lock.unlock() }
        return leaseInputs
    }

    func fetchCrowdloansOperation(
        connection _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol
    ) -> CompoundOperationWrapper<[Crowdloan]> {
        let result = projects
        let operation = ClosureOperation { try result.get() }
        lock.lock()
        projectOperations.append(operation)
        lock.unlock()
        return CompoundOperationWrapper(targetOperation: operation)
    }

    func fetchContributionOperation(
        connection _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol,
        accountId: AccountId,
        trieOrFundIndex: TrieOrFundIndex
    ) -> CompoundOperationWrapper<CrowdloanContributionResponse> {
        lock.lock()
        contributionInputs.append((accountId, trieOrFundIndex))
        let result = contributions[trieOrFundIndex] ?? .success(nil)
        lock.unlock()
        return CompoundOperationWrapper(targetOperation: ClosureOperation {
            try CrowdloanContributionResponse(
                accountId: accountId, trieOrFundIndex: trieOrFundIndex, contribution: result.get()
            )
        })
    }

    func fetchLeaseInfoOperation(
        connection _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol,
        paraIds: [ParaId]
    ) -> CompoundOperationWrapper<[ParachainLeaseInfo]> {
        lock.lock()
        leaseInputs.append(paraIds)
        let result = leases
        lock.unlock()
        return CompoundOperationWrapper(targetOperation: ClosureOperation { try result.get() })
    }
}

final class CrowdloanListReadRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var hasConnection = true
    var hasRuntime = true
    let runtime = CrowdloanListReadRuntime()
    let connection = MockConnection()
    var requestedConnections: [String] = []

    override func getConnection(for chainId: ChainModel.Id) -> ChainConnection? {
        requestedConnections.append(chainId)
        return hasConnection ? connection : nil
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? {
        hasRuntime ? runtime : nil
    }
}

final class CrowdloanListReadRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let failure = NSError(domain: "crowdloan-list-runtime", code: 19)
    var coderRequests = 0
    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        throw failure
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        throw failure
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        coderRequests += 1
        let error = failure
        return ClosureOperation { throw error }
    }
}
