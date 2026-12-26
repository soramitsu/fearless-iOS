@testable import fearless
import BigInt
import RobinHood
import SSFUtils
import XCTest

final class PoolOperationFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "pool", symbol: "POOL", precision: 2)
    let account = Data(repeating: 7, count: 32)
    let storage = PoolOperationStorage()
    let registry: PoolOperationRegistry
    let factory: StakingPoolOperationFactory
    var error: NSError { NSError(domain: "pool operation fixture", code: 71) }

    init() throws {
        registry = PoolOperationRegistry(runtime: try PoolOperationRuntime())
        factory = StakingPoolOperationFactory(
            chainAsset: asset, storageRequestFactory: storage, chainRegistry: registry
        )
    }

    func execute<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    func key(_ id: UInt32) throws -> Data { Data(repeating: 0, count: 40) + (try id.scaleEncoded()) }
    func pool(_ id: UInt32, name: String? = nil, points: String = "123456", state: String = "Open") throws {
        try storage.put(.bondedPools, key: key(id), value: info(points: points, state: state))
        if let name = name { try metadata(id, data: Data(name.utf8)) }
    }

    func metadata(_ id: UInt32, data: Data?) throws {
        try storage.put(.stakingPoolMetadata, key: key(id), value: data?.base64EncodedString())
    }

    func info(points: String = "123456", state: String = "Open") -> [String: Any] {
        ["points": points, "state": [state], "memberCounter": "3",
         "roles": ["depositor": account.base64EncodedString(), "root": account.base64EncodedString()]]
    }

    func member(unbonding: [[String: String]] = []) -> [String: Any] {
        ["poolId": "17", "points": "123456789012345678901234567890",
         "lastRecordedRewardCounter": "19",
         "unbondingEras": unbonding]
    }
}
