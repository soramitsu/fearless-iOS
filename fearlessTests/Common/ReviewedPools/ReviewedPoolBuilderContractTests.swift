import BigInt
import Foundation
import SSFPools
import XCTest
@testable import fearless

final class ReviewedPoolBuilderContractTests: XCTestCase {
    func testNewPoolDepositRechecksStateAndSubmitsOneOrderedAtomicBatch() async throws {
        let f = try ReviewedPoolFixture(); let service = try f.service()
        let result = try await service.submit(liquidityOperation: f.supply())
        XCTAssertEqual(result, "0xreviewed-pool")
        XCTAssertEqual(f.extrinsic.estimates.count, 2)
        XCTAssertEqual(f.extrinsic.submissions.count, 1)
        XCTAssertEqual(f.upstream.availableCalls, 2)
        XCTAssertEqual(f.balances.reads.map { $0.0 }, [f.chain.chainId, f.chain.chainId])
        XCTAssertEqual(f.balances.reads.map { $0.1 }, [f.wallet.metaId, f.wallet.metaId])
        XCTAssertEqual(f.extrinsic.queues, Array(repeating: DispatchQueue.main.label, count: 3))
        for builder in f.extrinsic.estimates + f.extrinsic.submissions {
            XCTAssertEqual(builder.paths, ["TradingPair.register", "PoolXYK.initialize_pool", "PoolXYK.deposit_liquidity"])
            XCTAssertEqual(builder.atomic, [true])
            let deposit = try XCTUnwrap(builder.deposits.first)
            XCTAssertEqual(deposit.dexId, "0")
            XCTAssertEqual(deposit.assetA.value, PolkamarktConstants.feeAssetId)
            XCTAssertEqual(deposit.assetB.value, ReviewedPoolFixture.targetId)
            XCTAssertEqual(deposit.desiredA, "200"); XCTAssertEqual(deposit.desiredB, "3000")
            XCTAssertEqual(deposit.minA, "198"); XCTAssertEqual(deposit.minB, "2970")
            XCTAssertEqual(builder.registrations.first?.baseAssetId.value, deposit.assetA.value)
            XCTAssertEqual(builder.initializations.first?.assetB.value, deposit.assetB.value)
        }
    }

    func testExistingPoolDepositReadsReservesAndOmitsPoolCreation() async throws {
        let f = try ReviewedPoolFixture(); f.upstream.available = .success([f.pool()])
        let service = try f.service(); _ = try await service.submit(liquidityOperation: f.supply())
        XCTAssertEqual(f.storage.reserveRequests.count, 2)
        for builder in f.extrinsic.estimates + f.extrinsic.submissions {
            XCTAssertEqual(builder.paths, ["PoolXYK.deposit_liquidity"])
            XCTAssertEqual(builder.atomic, [true]); XCTAssertTrue(builder.registrations.isEmpty)
        }
    }

    func testPoolCreatedBetweenReviewRoundsUsesOnlySecondRoundsBuilder() async throws {
        let f = try ReviewedPoolFixture()
        f.extrinsic.onEstimate = {
            [weak f] count in if count == 1, let f {
                f.upstream.available = .success([f.pool()])
            }
        }
        let service = try f.service(); _ = try await service.submit(liquidityOperation: f.supply())
        XCTAssertEqual(f.extrinsic.estimates.map { $0.paths.count }, [3, 1])
        XCTAssertEqual(f.extrinsic.submissions.first?.paths, ["PoolXYK.deposit_liquidity"])
        XCTAssertEqual(f.storage.reserveRequests.count, 1)
    }

    func testWithdrawalRecomputesCurrentMarkerAmountForEveryRound() async throws {
        let f = try ReviewedPoolFixture(); f.addPosition()
        f.extrinsic.onEstimate = { [weak f] count in
            if count == 1, let f {
                f.storage.reserveValues = .success([f.reserves(base: 20000)]); f.storage.issuance = .success([Data([1]): 4000])
            }
        }
        let service = try f.service(); _ = try await service.submit(liquidityOperation: f.withdraw())
        XCTAssertEqual(f.extrinsic.estimates.compactMap { $0.withdrawals.first?.assetDesired }, ["30", "60"])
        let builder = try XCTUnwrap(f.extrinsic.submissions.first)
        let withdrawal = try XCTUnwrap(builder.withdrawals.first)
        XCTAssertEqual(builder.paths, ["PoolXYK.withdraw_liquidity"])
        XCTAssertEqual(withdrawal.assetDesired, "60")
        XCTAssertEqual(withdrawal.minA, "297"); XCTAssertEqual(withdrawal.minB, "5940")
        XCTAssertEqual(f.upstream.requestedAccounts, [f.wallet.substrateAccountId, f.wallet.substrateAccountId].compactMap { $0 })
    }

    func testFeeQuoteRemainsAvailableWithoutMutationConsentAndDoesNotReadBalances() async throws {
        let f = try ReviewedPoolFixture(); f.enabled = false; f.disclaimer = false
        let service = try f.service(); let fee = try await service.estimateFee(liquidityOperation: f.supply())
        XCTAssertEqual(fee, 7); XCTAssertEqual(f.extrinsic.estimates.count, 1)
        XCTAssertTrue(f.balances.reads.isEmpty); XCTAssertTrue(f.extrinsic.submissions.isEmpty)
    }

    func testZeroFeeIsRejectedBeforeAnyBalanceOrSigningCall() async throws {
        let fixture = try ReviewedPoolFixture()
        fixture.extrinsic.fees = [0]
        try await fixture.assertError(.feeUnavailable)
        XCTAssertTrue(fixture.balances.reads.isEmpty)
        XCTAssertTrue(fixture.extrinsic.submissions.isEmpty)
    }

    func testInvalidPoolEstimateCanRetryWithoutReportingAnOutage() async throws {
        let fixture = try ReviewedPoolFixture()
        fixture.extrinsic.fees = [0, 8]
        let service = try fixture.service()
        do {
            _ = try await service.estimateFee(liquidityOperation: fixture.supply())
            XCTFail("A zero estimate should fail")
        } catch let error as ReviewedPolkaswapPoolSubmissionError {
            XCTAssertEqual(error, .feeUnavailable)
            XCTAssertTrue(error.isTemporary)
            XCTAssertTrue(error.message(for: Locale(identifier: "en")).hasSuffix("SORA-FEE"))
        }
        let fee = try await service.estimateFee(liquidityOperation: fixture.supply())
        XCTAssertEqual(fee, 8)
        XCTAssertTrue(fixture.balances.reads.isEmpty)
        XCTAssertTrue(fixture.extrinsic.submissions.isEmpty)
    }

    func testExactCombinedXorDepositAndSecondFeeBalanceCanSubmit() async throws {
        let f = try ReviewedPoolFixture(); try f.setBalance("xor", amount: 209)
        let service = try f.service(); let result = try await service.submit(liquidityOperation: f.supply())
        XCTAssertEqual(result, "0xreviewed-pool"); XCTAssertEqual(f.extrinsic.submissions.count, 1)
    }

    func testSecondFeeIncreaseCannotSpendXorReservedForTheDeposit() async throws {
        let f = try ReviewedPoolFixture(); try f.setBalance("xor", amount: 208)
        try await f.assertError(.insufficientAsset)
        XCTAssertEqual(f.extrinsic.estimates.count, 2); XCTAssertEqual(f.balances.reads.count, 2)
    }

    func testTargetBalanceUsesAssetPrecisionWithoutRoundingUpFunds() async throws {
        let f = try ReviewedPoolFixture(); try f.setBalance("token", amount: 2999)
        try await f.assertError(.insufficientAsset)
        XCTAssertEqual(f.extrinsic.estimates.count, 1)
    }

    func testWithdrawalRequiresEnoughCurrentXorForTheSecondFee() async throws {
        let f = try ReviewedPoolFixture(); f.addPosition(); try f.setBalance("xor", amount: 8)
        try await f.assertError(.insufficientFee, operation: f.withdraw())
        XCTAssertEqual(f.extrinsic.estimates.count, 2)
    }
}
