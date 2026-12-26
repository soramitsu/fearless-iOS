import BigInt
@testable import fearless
import XCTest

final class DemeterMutationBoundaryContractTests: XCTestCase {
    private typealias F = DemeterContractFixture

    func testMissingPalletOrRequiredStorageRejectsBeforePoolBinding() throws {
        for capabilities in [F.capabilities(pallet: false), F.capabilities(storage: ["Pools"]), F.capabilities(storage: ["TokenInfos"])] {
            F.assertError(.runtimeUnavailable) {
                _ = try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot(capabilities: capabilities))
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot()))
    }

    func testEachMutationRequiresItsOwnRuntimeCall() throws {
        let rows: [(DemeterMutation, String)] = [(.deposit(pool: F.pool(), amount: "1"), "deposit"), (.withdraw(pool: F.pool(), amount: "1"), "withdraw"), (.claim(pool: F.pool()), "getRewards")]
        for (mutation, missing) in rows {
            F.assertError(.runtimeCallUnavailable) {
                _ = try DemeterMutationBoundaryValidator.bind(mutation, to: F.snapshot(capabilities: F.capabilities(calls: Set(["deposit", "withdraw", "getRewards"]).subtracting([missing]))))
            }
            XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(mutation, to: F.snapshot()))
        }
    }

    func testEveryIdentityComponentMustMatchTheAuthoritativePool() throws {
        for identity in [F.identity(base: F.other), F.identity(token: F.other), F.identity(reward: F.other), F.identity(farm: false)] {
            F.assertError(.poolUnavailable) {
                _ = try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(identity), amount: "1"), to: F.snapshot())
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot()))
    }

    func testDuplicateAuthoritativePoolsFailClosedInsteadOfChoosingFirst() throws {
        F.assertError(.poolUnavailable) {
            _ = try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot(pools: [F.pool(), F.pool(multiplier: "900")]))
        }
        let result = try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot())
        XCTAssertEqual(F.boundPool(result), F.pool())
    }

    func testAllThreeBoundMutationsUseFreshPoolMetadataRatherThanReviewSnapshot() throws {
        let stale = F.pool(multiplier: "999")
        let current = F.pool(multiplier: "5")
        let mutations: [DemeterMutation] = [.deposit(pool: stale, amount: "23"), .withdraw(pool: stale, amount: "17"), .claim(pool: stale)]
        for mutation in mutations {
            let bound = try DemeterMutationBoundaryValidator.bind(mutation, to: F.snapshot(pools: [current]))
            XCTAssertEqual(F.boundPool(bound), current)
            XCTAssertEqual(bound.authorizationFields, mutation.authorizationFields)
        }
    }

    func testCaseVariantsBindToExactCurrentRuntimeSpelling() throws {
        let upper = F.identity(base: F.base.uppercased(), token: F.token.uppercased(), reward: F.reward.uppercased())
        let result = try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(upper), amount: "4"), to: F.snapshot())
        XCTAssertEqual(F.boundPool(result).identity, F.identity())
        XCTAssertEqual(result.authorizationFields, ["withdraw", F.base, F.token, F.reward, "true", "4"])
    }

    func testRemovedPoolRejectsDepositButAllowsExistingPositionExitAndClaim() throws {
        let removed = F.pool(removed: true)
        let snapshot = F.snapshot(pools: [removed])
        F.assertError(.poolClosed) { _ = try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: snapshot) }
        XCTAssertEqual(try F.boundPool(DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: "100"), to: snapshot)), removed)
        XCTAssertEqual(try F.boundPool(DemeterMutationBoundaryValidator.bind(.claim(pool: F.pool()), to: snapshot)), removed)
    }

    func testInvalidDepositAndWithdrawalAmountsCannotBind() throws {
        for raw in ["", "0", "-1", "1.5", "not-a-number"] {
            for mutation in [DemeterMutation.deposit(pool: F.pool(), amount: raw), .withdraw(pool: F.pool(), amount: raw)] {
                F.assertError(.invalidAmount) { _ = try DemeterMutationBoundaryValidator.bind(mutation, to: F.snapshot()) }
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.deposit(pool: F.pool(), amount: "1"), to: F.snapshot()))
    }

    func testAmountsAboveUInt128RemainExactAndRespectPositionBoundary() throws {
        let snapshot = F.snapshot(positions: [F.position(amount: F.huge)])
        let result = try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: F.huge), to: snapshot)
        XCTAssertEqual(result.authorizationFields.last, F.huge)
        let tooMuch = try (XCTUnwrap(BigUInt(F.huge)) + 1).description
        F.assertError(.insufficientPosition) { _ = try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: tooMuch), to: snapshot) }
    }

    func testMissingDuplicateAndForeignPositionsCannotAuthorizeWithdrawalOrClaim() throws {
        for positions in [[], [F.position(), F.position()], [F.position(F.identity(reward: F.other))]] {
            for mutation in [DemeterMutation.withdraw(pool: F.pool(), amount: "1"), .claim(pool: F.pool())] {
                F.assertError(.positionUnavailable) { _ = try DemeterMutationBoundaryValidator.bind(mutation, to: F.snapshot(positions: positions)) }
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.claim(pool: F.pool()), to: F.snapshot()))
    }

    func testMalformedPositionAmountsAreUnavailableRatherThanZeroOrSuccess() {
        F.assertError(.positionUnavailable) {
            _ = try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: "1"), to: F.snapshot(positions: [F.position(amount: "invalid")]))
        }
        F.assertError(.positionUnavailable) {
            _ = try DemeterMutationBoundaryValidator.bind(.claim(pool: F.pool()), to: F.snapshot(positions: [F.position(rewards: "invalid")]))
        }
    }

    func testWithdrawalAllowsExactFullPositionAndRejectsOneMore() throws {
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: "100"), to: F.snapshot()))
        F.assertError(.insufficientPosition) { _ = try DemeterMutationBoundaryValidator.bind(.withdraw(pool: F.pool(), amount: "101"), to: F.snapshot()) }
    }

    func testClaimRequiresPositiveRewardsEvenWhenPooledTokensRemain() throws {
        F.assertError(.claimUnavailable) {
            _ = try DemeterMutationBoundaryValidator.bind(.claim(pool: F.pool()), to: F.snapshot(positions: [F.position(rewards: "0")]))
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.bind(.claim(pool: F.pool()), to: F.snapshot(positions: [F.position(amount: "0", rewards: "1")])))
    }

    func testZeroNetworkFeeIsUnavailableInsteadOfFreeAuthorization() throws {
        F.assertError(.runtimeUnavailable) {
            _ = try DemeterMutationBoundaryValidator.validate(.claim(pool: F.pool()), snapshot: F.snapshot(), balances: F.balances(), requiredFee: 0)
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(.claim(pool: F.pool()), snapshot: F.snapshot(), balances: F.balances(), requiredFee: 1))
    }

    func testFeeKeyRequiresExactChainAssetAndKnownSpendable() throws {
        for balances in [F.balances(feeKey: nil), F.balances(feeKey: F.key(F.fee, chain: "other-chain")), F.balances(feeKey: F.key(F.other)), F.balances(fee: nil)] {
            F.assertError(.balanceUnavailable) {
                _ = try DemeterMutationBoundaryValidator.validate(.claim(pool: F.pool()), snapshot: F.snapshot(), balances: balances, requiredFee: 1)
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(.claim(pool: F.pool()), snapshot: F.snapshot(), balances: F.balances(), requiredFee: 1))
    }

    func testDepositRequiresExactPoolKeyAndKnownSpendable() throws {
        for balances in [F.balances(poolKey: nil), F.balances(poolKey: F.key(F.token, chain: "other-chain")), F.balances(poolKey: F.key(F.other)), F.balances(pool: nil)] {
            F.assertError(.balanceUnavailable) {
                _ = try DemeterMutationBoundaryValidator.validate(.deposit(pool: F.pool(), amount: "1"), snapshot: F.snapshot(), balances: balances, requiredFee: 1)
            }
        }
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(.deposit(pool: F.pool(), amount: "1"), snapshot: F.snapshot(), balances: F.balances(), requiredFee: 1))
    }

    func testWithdrawalAndClaimNeedFeeButDoNotRequireDepositBalance() throws {
        for mutation in [DemeterMutation.withdraw(pool: F.pool(), amount: "1"), .claim(pool: F.pool())] {
            XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(mutation, snapshot: F.snapshot(), balances: F.balances(poolKey: nil, pool: nil, fee: 2), requiredFee: 2))
            F.assertError(.insufficientFee) {
                _ = try DemeterMutationBoundaryValidator.validate(mutation, snapshot: F.snapshot(), balances: F.balances(poolKey: nil, pool: nil, fee: 1), requiredFee: 2)
            }
        }
    }

    func testSeparatePoolAndFeeBalancesUseInclusiveIndependentBoundaries() throws {
        let mutation = DemeterMutation.deposit(pool: F.pool(), amount: "100")
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(mutation, snapshot: F.snapshot(), balances: F.balances(pool: 100, fee: 2), requiredFee: 2))
        F.assertError(.insufficientAsset) { _ = try DemeterMutationBoundaryValidator.validate(mutation, snapshot: F.snapshot(), balances: F.balances(pool: 99, fee: 2), requiredFee: 2) }
        F.assertError(.insufficientFee) { _ = try DemeterMutationBoundaryValidator.validate(mutation, snapshot: F.snapshot(), balances: F.balances(pool: 100, fee: 1), requiredFee: 2) }
    }

    func testSameXorDepositReservesAmountPlusFeeAtExactBoundary() throws {
        let pool = F.pool(F.identity(token: F.fee))
        let snapshot = F.snapshot(pools: [pool])
        let balances = F.balances(poolKey: F.key(F.fee), pool: 100, fee: 100)
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(.deposit(pool: pool, amount: "98"), snapshot: snapshot, balances: balances, requiredFee: 2))
        F.assertError(.insufficientAsset) { _ = try DemeterMutationBoundaryValidator.validate(.deposit(pool: pool, amount: "99"), snapshot: snapshot, balances: balances, requiredFee: 2) }
    }

    func testSameXorAmountPlusFeeDoesNotOverflowMachineIntegers() throws {
        let amount = try XCTUnwrap(BigUInt(F.huge))
        let pool = F.pool(F.identity(token: F.fee))
        let snapshot = F.snapshot(pools: [pool])
        XCTAssertNoThrow(try DemeterMutationBoundaryValidator.validate(.deposit(pool: pool, amount: F.huge), snapshot: snapshot, balances: F.balances(poolKey: F.key(F.fee), pool: amount + 9, fee: amount + 9), requiredFee: 9))
        F.assertError(.insufficientAsset) { _ = try DemeterMutationBoundaryValidator.validate(.deposit(pool: pool, amount: F.huge), snapshot: snapshot, balances: F.balances(poolKey: F.key(F.fee), pool: amount + 8, fee: amount + 8), requiredFee: 9) }
    }
}
