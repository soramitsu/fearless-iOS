@testable import fearless
import SSFModels
import SSFUtils
import XCTest

struct DemeterSnapshotFixture {
    let display = DemeterDisplayFixture()
    let storage = DemeterSnapshotStorage()
    let runtime: DemeterSnapshotRuntime
    let registry: DemeterSnapshotRegistry

    init(
        module: String = "DemeterFarmingPlatform",
        paths: [String] = ["Pools", "TokenInfos", "UserInfos"],
        calls: [String] = ["deposit", "withdraw", "get_rewards"]
    ) throws {
        runtime =
            try DemeterSnapshotRuntime(factory: DemeterSnapshotCoder(
                module: module,
                storage: paths,
                calls: calls
            ))
        registry = DemeterSnapshotRegistry(runtime: runtime)
    }

    func service() throws -> DemeterRuntimeService {
        try XCTUnwrap(DemeterRuntimeService(
            wallet: display.wallet, chain: display.chain, chainRegistry: registry, storageFactory: storage
        ))
    }

    var poolKey: Data {
        Data(repeating: 0x88, count: 32) + Data(repeating: 0x11, count: 32) + Data(repeating: 0x22, count: 32)
    }

    var rewardKey: Data { Data(repeating: 0x88, count: 32) + Data(repeating: 0x22, count: 32) }

    func pool(farm: Bool = true, removed: Bool = false) -> [String: Any] {
        ["multiplier": "2", "depositFee": "123", "isCore": true, "isFarm": farm,
         "totalTokensInPool": "123456789012345678901234567890", "rewards": "9",
         "rewardsToBeDistributed": "8", "isRemoved": removed,
         "baseAsset": ["code": Data(repeating: 0x00, count: 32).base64EncodedString()]]
    }

    func reward() -> [String: Any] {
        ["farmsTotalMultiplier": "1", "stakingTotalMultiplier": "2", "tokenPerBlock": "3",
         "farmsAllocation": "4", "stakingAllocation": "5"]
    }

    func position(farm: Bool = true) -> [String: Any] {
        ["baseAsset": ["code": Data(repeating: 0x00, count: 32).base64EncodedString()],
         "poolAsset": ["code": Data(repeating: 0x11, count: 32).base64EncodedString()],
         "rewardAsset": ["code": Data(repeating: 0x22, count: 32).base64EncodedString()],
         "isFarm": farm, "pooledTokens": "123456789012345678901234567890", "rewards": "42"]
    }

    func assertFailure(_ expected: Error, file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            _ = try await service().snapshot()
            XCTFail("Snapshot should propagate its underlying failure", file: file, line: line)
        } catch {
            XCTAssertEqual(error as NSError, expected as NSError, file: file, line: line)
        }
    }
}
