import XCTest
import SSFUtils
import SSFModels
import RobinHood
@testable import fearless

final class AssetHubOperationIntegrationTests: XCTestCase {
    func testPayoutDiscoveryIncludesFormerNomineesAndFiltersClaimedHistoricalPages() async throws {
        let fixture = try AssetHubStorageFixture()
        let validator = Data(repeating: 1, count: 32)
        let nominator = Data(repeating: 2, count: 32)
        try baseEra(fixture, validator: validator)
        let page = "{\"pageTotal\":\"200\",\"others\":[{\"who\":\"\(nominator.toHex(includePrefix: true))\",\"value\":\"200\"}]}"
        _ = try fixture.put(.erasStakersPaged, json: page, era: 11, account: validator, page: 0)
        _ = try fixture.put(.erasStakersPaged, json: page, era: 10, account: validator, page: 0)
        _ = try fixture.put(.claimedRewards, json: "[\"0\"]", era: 10, account: validator)
        let factory = AssetHubPayoutsOperationFactory(chain: try chain(fixture), account: nominator, validatorMode: false, runtime: fixture.runtime, engine: fixture)
        let result = try await run(factory.create())
        XCTAssertEqual(result.payouts.count, 1)
        let payout = try XCTUnwrap(result.payouts.first)
        XCTAssertEqual(payout.era, 11)
        XCTAssertEqual(payout.page, 0)
        XCTAssertEqual(payout.validator, validator)
        XCTAssertEqual(payout.reward, Decimal(string: "0.0000001601"))
        let nominationsPrefix = try StorageKeyFactory().key(from: .nominations).toHex(includePrefix: true)
        XCTAssertFalse(fixture.requests.contains { String(describing: $0.1).contains(nominationsPrefix) }, "Former nominations must be discovered from historical pages")
    }

    func testOwnOnlyValidatorVirtualPagePaysOrdinaryAndSeparateIncentive() async throws {
        let fixture = try AssetHubStorageFixture()
        let validator = Data(repeating: 1, count: 32)
        try baseEra(fixture, validator: validator)
        _ = try fixture.put(.erasStakersOverview, json: "{\"total\":\"100\",\"own\":\"100\",\"nominatorCount\":\"0\",\"pageCount\":\"0\"}", era: 11, account: validator)
        _ = try fixture.put(.validatorIncentiveBudget, json: "\"1000\"", era: 11)
        _ = try fixture.put(.validatorIncentiveWeight, json: "\"4\"", era: 11, account: validator)
        _ = try fixture.put(.sumWeightedPoints, json: "\"12\"", era: 11)
        let factory = AssetHubPayoutsOperationFactory(chain: try chain(fixture), account: validator, validatorMode: true, runtime: fixture.runtime, engine: fixture)
        let result = try await run(factory.create())
        XCTAssertEqual(result.payouts.count, 1)
        XCTAssertEqual(result.payouts.first?.page, 0)
        XCTAssertEqual(result.payouts.first?.reward, Decimal(string: "0.0000004"))
    }

    func testValidatorSlashWarningsUsePostNominationEraAndFinalizedStorage() async throws {
        let fixture = try AssetHubStorageFixture()
        let first = Data(repeating: 1, count: 32)
        let second = Data(repeating: 2, count: 32)
        _ = try fixture.put(.validatorSlashInEra, json: "[\"1\",\"10\"]", era: 11, account: first)
        _ = try fixture.put(.validatorSlashInEra, json: "[\"1\",\"10\"]", era: 9, account: second)
        let result = try await run(AssetHubSlashesOperationFactory(engine: fixture, runtime: fixture.runtime).validatorSlashes(ids: [first, first, second], submittedIn: 10))
        XCTAssertEqual(result[first], true)
        XCTAssertEqual(result[second], false)
        XCTAssertEqual(result.count, 2)
    }

    private func baseEra(_ fixture: AssetHubStorageFixture, validator: Data) throws {
        _ = try fixture.put(.activeEra, json: "{\"index\":\"12\",\"start\":null}")
        _ = try fixture.put(.currentEra, json: "\"12\"")
        _ = try fixture.put(.erasStakersOverview, json: "{\"total\":\"300\",\"own\":\"100\",\"nominatorCount\":\"1\",\"pageCount\":\"1\"}", era: 11, account: validator)
        _ = try fixture.put(.erasPrefs, json: "{\"commission\":\"200000000\",\"blocked\":false}", era: 11, account: validator)
        _ = try fixture.put(.totalValidatorReward, json: "\"3000\"", era: 11)
        _ = try fixture.put(.rewardPointsPerValidator, json: "{\"total\":\"3\",\"individual\":[[\"\(validator.toHex(includePrefix: true))\",\"3\"]]}", era: 11)
    }

    private func chain(_ fixture: AssetHubStorageFixture) throws -> ChainModel {
        let route = try XCTUnwrap(AssetHubStakingRoute.staking(on: fixture.runtime.chainId))
        let json: [String: Any] = ["chainId": route.stakingChainId, "parentId": route.relayChainId, "name": "Asset Hub", "disabled": false,
                                   "assets": [["id": route.nativeAssetId, "name": "DOT", "symbol": "DOT", "precision": 10, "isUtility": true, "type": "normal"]],
                                   "nodes": [["url": "wss://example.com", "name": "test"]], "addressPrefix": 0]
        return try XCTUnwrap(AssetHubStakingRoute.applying(to: [JSONDecoder().decode(ChainModel.self, from: JSONSerialization.data(withJSONObject: json))]).first)
    }

    private func run<Value>(_ wrapper: CompoundOperationWrapper<Value>) async throws -> Value {
        let queue = OperationQueue()
        return try await withCheckedThrowingContinuation { continuation in
            wrapper.targetOperation.completionBlock = {
                continuation.resume(with: Result { try wrapper.targetOperation.extractNoCancellableResultData() })
            }
            queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        }
    }
}
