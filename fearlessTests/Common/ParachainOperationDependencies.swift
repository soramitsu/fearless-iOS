@testable import fearless
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

final class ParachainOperationRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var hasConnection = true
    var hasRuntime = true
    var runtimeOverride: RuntimeProviderProtocol?
    let runtime: RelayValidatorRuntimeProvider
    init(failingRuntime: Bool = false) throws {
        runtime = try RelayValidatorRuntimeProvider(failing: failingRuntime)
    }

    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? MockConnection() :
        nil
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ?
        (runtimeOverride ?? runtime) : nil
    }
}

final class ParachainOperationIdentity: IdentityOperationFactoryProtocol {
    var identities: [String: AccountIdentity] = [:]
    var failure: Error?
    private(set) var requested: [Data] = []
    func createIdentityWrapper(
        for accountIdClosure: @escaping () throws -> [AccountId], engine _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol, chain _: ChainModel
    ) -> CompoundOperationWrapper<[AccountAddress: AccountIdentity]> {
        CompoundOperationWrapper(targetOperation: ClosureOperation {
            self.requested = try accountIdClosure()
            if let failure = self.failure { throw failure }
            return self.identities
        })
    }
}

final class ParachainOperationRewards: RewardOperationFactoryProtocol {
    struct Response: CollatorAprResponse { let collatorAprInfos: [CollatorAprInfoProtocol] }
    struct Item: CollatorAprInfoProtocol { let collatorId: String; let apr: Double }
    var items: [CollatorAprInfoProtocol] = []
    var failure: Error?
    private(set) var requested: [Data] = []
    func createAprOperation(
        for idsClosure: @escaping () throws -> [AccountId],
        dependingOn roundIdOperation: BaseOperation<String>
    ) -> BaseOperation<CollatorAprResponse> {
        ClosureOperation {
            guard let result = roundIdOperation.result else { throw self.unsupported() }
            _ = try result.get()
            self.requested = try idsClosure()
            if let failure = self.failure { throw failure }
            return Response(collatorAprInfos: self.items)
        }
    }

    func createLastRoundOperation() -> BaseOperation<String> { ClosureOperation { "19" } }
    func createHistoryOperation(
        address _: String, startTimestamp _: Int64?, endTimestamp _: Int64?
    ) -> BaseOperation<RewardOrSlashResponse> { ClosureOperation { throw self.unsupported() } }
    func createDelegatorRewardsOperation(
        address _: String, startTimestamp _: Int64?, endTimestamp _: Int64?
    ) -> BaseOperation<RewardHistoryResponseProtocol> { ClosureOperation { throw self.unsupported() } }
    private func unsupported() -> NSError { NSError(domain: "unexpected reward request", code: 1) }
}
