@testable import fearless
import RobinHood
import SSFUtils
import XCTest

final class ParachainOperationFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "parachain", symbol: "PARA", precision: 2)
    let first = Data(repeating: 1, count: 32)
    let second = Data(repeating: 2, count: 32)
    let storage = ParachainOperationStorage()
    let identities = ParachainOperationIdentity()
    let rewards = ParachainOperationRewards()
    let registry: ParachainOperationRegistry
    let factory: ParachainCollatorOperationFactory
    init(failingRuntime: Bool = false) throws {
        registry = try ParachainOperationRegistry(failingRuntime: failingRuntime)
        factory = ParachainCollatorOperationFactory(
            asset: asset.asset, chain: asset.chain, storageRequestFactory: storage,
            identityOperationFactory: identities, subqueryOperationFactory: rewards, chainRegistry: registry
        )
    }

    func execute<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    func address(_ id: Data) throws -> String {
        try AddressFactory.address(for: id, chainFormat: asset.chain.chainFormat)
    }

    func key(_ id: Data) -> Data { Data(repeating: 0, count: 48) + id }
    func metadata(total: String = "250", status: String = "Active") -> [String: Any] {
        ["bond": "100", "delegationCount": "2", "totalCounted": total, "lowestTopDelegationAmount": "20",
         "highestBottomDelegationAmount": "10", "lowestBottomDelegationAmount": "5", "topCapacity": ["Full"],
         "bottomCapacity": ["Partial"], "status": [status]]
    }

    func ids(_ ids: [Data]) -> CompoundOperationWrapper<[Data]> {
        CompoundOperationWrapper(targetOperation: ClosureOperation { ids })
    }

    var error: NSError { NSError(domain: "parachain fixture", code: 23) }
}
