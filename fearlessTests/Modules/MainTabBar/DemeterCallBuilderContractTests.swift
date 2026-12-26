import BigInt
@testable import fearless
import Foundation
import XCTest

final class DemeterCallBuilderContractTests: XCTestCase {
    private typealias F = DemeterContractFixture

    func testDepositClosureAddsExactTypedRuntimeCallAndHugeIntegerWithoutConversion() throws {
        let recorder = DemeterContractBuilder()
        let closure = try DemeterMutationCallBuilder().builder(for: .deposit(pool: F.pool(), amount: F.huge), capabilities: F.capabilities())
        XCTAssertTrue(try closure(recorder) === recorder)
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.deposit"])
        let args = try XCTUnwrap(recorder.deposits.first)
        XCTAssertEqual(recorder.deposits.count, 1)
        XCTAssertEqual(args.baseAsset.value, F.base)
        XCTAssertEqual(args.poolAsset.value, F.token)
        XCTAssertEqual(args.rewardAsset.value, F.reward)
        XCTAssertTrue(args.isFarm)
        XCTAssertEqual(args.pooledTokens, F.huge)
        XCTAssertTrue(recorder.withdrawals.isEmpty)
        XCTAssertTrue(recorder.claims.isEmpty)
        let encoded = try XCTUnwrap(recorder.encoded.first)
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [Any])
        let inner = try XCTUnwrap(outer[1] as? [Any])
        let fields = try XCTUnwrap(inner[1] as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["base_asset", "pool_asset", "reward_asset", "is_farm", "pooled_tokens"])
        for (key, firstByte) in [("base_asset", "1"), ("pool_asset", "3"), ("reward_asset", "4")] {
            let asset = try XCTUnwrap(fields[key] as? [String: Any])
            XCTAssertEqual(asset["code"] as? [String], [firstByte] + Array(repeating: "0", count: 31))
        }
        XCTAssertEqual(fields["pooled_tokens"] as? String, F.huge)
        XCTAssertEqual(fields["is_farm"] as? Bool, true)
    }

    func testWithdrawClosurePreservesNonFarmIdentityAndRemovedPoolExit() throws {
        let recorder = DemeterContractBuilder()
        let closure = try DemeterMutationCallBuilder().builder(for: .withdraw(pool: F.pool(F.identity(farm: false), removed: true), amount: "41"), capabilities: F.capabilities())
        _ = try closure(recorder)
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.withdraw"])
        let args = try XCTUnwrap(recorder.withdrawals.first)
        XCTAssertEqual(recorder.withdrawals.count, 1)
        XCTAssertEqual(args.baseAsset.value, F.base)
        XCTAssertEqual(args.poolAsset.value, F.token)
        XCTAssertEqual(args.rewardAsset.value, F.reward)
        XCTAssertFalse(args.isFarm)
        XCTAssertEqual(args.pooledTokens, "41")
    }

    func testClaimClosureHasOnlyExactPoolIdentityAndNoInventedAmount() throws {
        let recorder = DemeterContractBuilder()
        _ = try DemeterMutationCallBuilder().builder(for: .claim(pool: F.pool(removed: true)), capabilities: F.capabilities())(recorder)
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.getRewards"])
        let args = try XCTUnwrap(recorder.claims.first)
        XCTAssertEqual(args.baseAsset.value, F.base)
        XCTAssertEqual(args.poolAsset.value, F.token)
        XCTAssertEqual(args.rewardAsset.value, F.reward)
        XCTAssertTrue(args.isFarm)
        let call = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(recorder.encoded.first)) as? [Any])
        XCTAssertEqual(call[0] as? String, "DemeterFarmingPlatform")
        let inner = try XCTUnwrap(call[1] as? [Any])
        XCTAssertEqual(inner[0] as? String, "getRewards")
        let fields = try XCTUnwrap(inner[1] as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["base_asset", "pool_asset", "reward_asset", "is_farm"])
    }

    func testResolvedRuntimeSpellingIsPassedThroughForEveryAction() throws {
        let capabilities = F.capabilities(calls: ["DePoSiT", "WITHDRAW", "get_rewards"])
        let mutations: [DemeterMutation] = [.deposit(pool: F.pool(), amount: "1"), .withdraw(pool: F.pool(), amount: "1"), .claim(pool: F.pool())]
        let recorder = DemeterContractBuilder()
        for mutation in mutations {
            _ = try DemeterMutationCallBuilder().builder(for: mutation, capabilities: capabilities)(recorder)
        }
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.DePoSiT", "DemeterFarmingPlatform.WITHDRAW", "DemeterFarmingPlatform.get_rewards"])
    }

    func testUnavailablePalletRejectsAllActionsWithoutReturningAClosure() {
        for mutation in [DemeterMutation.deposit(pool: F.pool(), amount: "1"), .withdraw(pool: F.pool(), amount: "1"), .claim(pool: F.pool())] {
            F.assertError(.runtimeUnavailable) { _ = try DemeterMutationCallBuilder().builder(for: mutation, capabilities: F.capabilities(pallet: false)) }
        }
    }

    func testUnavailableCallRejectsEachActionAndValidCallRemainsExecutable() throws {
        for mutation in [DemeterMutation.deposit(pool: F.pool(), amount: "1"), .withdraw(pool: F.pool(), amount: "1"), .claim(pool: F.pool())] {
            F.assertError(.runtimeCallUnavailable) { _ = try DemeterMutationCallBuilder().builder(for: mutation, capabilities: F.capabilities(calls: [])) }
            let recorder = DemeterContractBuilder()
            _ = try DemeterMutationCallBuilder().builder(for: mutation, capabilities: F.capabilities())(recorder)
            XCTAssertEqual(recorder.paths.count, 1)
        }
    }

    func testInvalidAmountsAndClosedDepositsCannotCreateCalls() {
        for raw in ["", "0", "-1", "1.5", "invalid"] {
            for mutation in [DemeterMutation.deposit(pool: F.pool(), amount: raw), .withdraw(pool: F.pool(), amount: raw)] {
                F.assertError(.runtimeCallUnavailable) { _ = try DemeterMutationCallBuilder().builder(for: mutation, capabilities: F.capabilities()) }
            }
        }
        F.assertError(.runtimeCallUnavailable) { _ = try DemeterMutationCallBuilder().builder(for: .deposit(pool: F.pool(removed: true), amount: "1"), capabilities: F.capabilities()) }
    }

    func testBuilderClosureIsDeferredAndUsesTheSuppliedRecorderEachTime() throws {
        let closure = try DemeterMutationCallBuilder().builder(for: .deposit(pool: F.pool(), amount: "19"), capabilities: F.capabilities())
        let first = DemeterContractBuilder()
        let second = DemeterContractBuilder()
        XCTAssertTrue(first.paths.isEmpty)
        XCTAssertTrue(second.paths.isEmpty)
        XCTAssertTrue(try closure(first) === first)
        XCTAssertTrue(second.paths.isEmpty)
        XCTAssertTrue(try closure(second) === second)
        XCTAssertEqual(first.paths, ["DemeterFarmingPlatform.deposit"])
        XCTAssertEqual(second.paths, first.paths)
        XCTAssertEqual(first.encoded, second.encoded)
    }

    func testTypedAddingFailurePropagatesTheExactErrorWithoutSigningOrBuilding() throws {
        let recorder = DemeterContractBuilder()
        let failure = DemeterContractFailure()
        recorder.failure = failure
        let closure = try DemeterMutationCallBuilder().builder(for: .withdraw(pool: F.pool(), amount: "1"), capabilities: F.capabilities())
        XCTAssertThrowsError(try closure(recorder)) { XCTAssertTrue(($0 as? DemeterContractFailure) === failure) }
        XCTAssertTrue(recorder.paths.isEmpty)
        recorder.failure = nil
        XCTAssertTrue(try closure(recorder) === recorder)
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.withdraw"])
    }

    func testMalformedRuntimeAssetEncodingFailureSurfacesFromTheExecutedClosure() throws {
        let recorder = DemeterContractBuilder()
        let closure = try DemeterMutationCallBuilder().builder(for: .claim(pool: F.pool(F.identity(base: "not-hex"))), capabilities: F.capabilities())
        XCTAssertThrowsError(try closure(recorder)) { error in
            guard case EncodingError.invalidValue = error else { return XCTFail("Expected exact asset encoding failure, got \(error)") }
        }
        XCTAssertTrue(recorder.paths.isEmpty)
        XCTAssertTrue(recorder.encoded.isEmpty)
        _ = try DemeterMutationCallBuilder().builder(for: .claim(pool: F.pool()), capabilities: F.capabilities())(recorder)
        XCTAssertEqual(recorder.paths, ["DemeterFarmingPlatform.getRewards"])
    }
}
