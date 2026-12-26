import Foundation
import XCTest
@testable import fearless

final class ReviewedPoolAuthorizationContractTests: XCTestCase {
    func testPausedMutationsNeverConstructAnExtrinsic() async throws {
        let f = try ReviewedPoolFixture(); f.enabled = false
        try await f.assertError(.actionsPaused); XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testMissingDisclaimerNeverEstimatesOrSigns() async throws {
        let f = try ReviewedPoolFixture(); f.disclaimer = false
        try await f.assertError(.disclaimerRequired); XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testWalletChangedBeforeReviewRejectsSubmission() async throws {
        let f = try ReviewedPoolFixture(); f.selected = AccountGenerator.generateMetaAccount()
        try await f.assertError(.selectedWalletChanged)
    }

    func testUnavailableRuntimeSnapshotCannotAuthorize() async throws {
        let f = try ReviewedPoolFixture(); f.runtime.snapshot = nil
        try await f.assertError(.runtimeUnavailable); XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testMissingChainCannotAuthorize() async throws {
        let f = try ReviewedPoolFixture(); f.registry.currentChain = nil
        try await f.assertError(.runtimeUnavailable)
    }

    func testMissingConnectionCannotAuthorize() async throws {
        let f = try ReviewedPoolFixture(); f.registry.engine = nil
        try await f.assertError(.runtimeUnavailable)
    }

    func testMissingLocalKeyCannotReachFeeEstimation() async throws {
        let f = try ReviewedPoolFixture(); f.keystore.available = false
        try await f.assertError(.signerUnavailable); XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testWalletChangedDuringFeeEstimationCannotReachSecondRound() async throws {
        let f = try ReviewedPoolFixture()
        f.extrinsic.onEstimate = { [weak f] _ in f?.selected = AccountGenerator.generateMetaAccount() }
        try await f.assertError(.selectedWalletChanged); XCTAssertEqual(f.extrinsic.estimates.count, 1)
    }

    func testConnectionReplacedDuringReviewCannotSignOnStaleConnection() async throws {
        let f = try ReviewedPoolFixture()
        f.extrinsic.onEstimate = { [weak f] _ in f?.registry.engine = PoolOperationEngine() }
        try await f.assertError(.runtimeUnavailable)
    }

    func testRuntimeSnapshotRemovedDuringReviewCannotSign() async throws {
        let f = try ReviewedPoolFixture()
        f.extrinsic.onEstimate = { [weak f] _ in f?.runtime.snapshot = nil }
        try await f.assertError(.runtimeUnavailable)
    }

    func testKeyRemovedDuringSecondRoundCannotSign() async throws {
        let f = try ReviewedPoolFixture()
        f.extrinsic.onEstimate = {
            [weak f] count in if count == 2 {
                f?.keystore.available = false
            }
        }
        try await f.assertError(.signerUnavailable); XCTAssertEqual(f.extrinsic.estimates.count, 2)
    }

    func testConsentRevokedWhileReadingBalancesCannotSign() async throws {
        let f = try ReviewedPoolFixture()
        f.balances.onRead = { [weak f] _ in f?.disclaimer = false }
        try await f.assertError(.disclaimerRequired)
    }

    func testInvalidDexCannotReadPoolsOrEstimate() async throws {
        let f = try ReviewedPoolFixture(); try await f.assertError(.invalidPair, operation: f.supply(dex: "1"))
        XCTAssertEqual(f.upstream.availableCalls, 0); XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testUnknownAssetCannotReadPoolsOrEstimate() async throws {
        let f = try ReviewedPoolFixture(); try await f.assertError(.invalidPair, operation: f.supply(baseId: "unregistered"))
        XCTAssertEqual(f.upstream.availableCalls, 0)
    }

    func testZeroAmountCannotReachPoolCreation() async throws {
        let f = try ReviewedPoolFixture(); try await f.assertError(.invalidAmount, operation: f.supply(base: 0))
        XCTAssertTrue(f.extrinsic.estimates.isEmpty)
    }

    func testCompleteSlippageCannotAuthorizeZeroMinimumOutputs() async throws {
        let f = try ReviewedPoolFixture(); try await f.assertError(.invalidAmount, operation: f.supply(slippage: 100))
    }

    func testDuplicateExactPoolIsAmbiguousAndCannotAuthorize() async throws {
        let f = try ReviewedPoolFixture(); f.upstream.available = .success([f.pool(), f.pool()])
        try await f.assertError(.invalidPair)
    }

    func testNewPoolRequiresRegisterCapabilityBeforeEstimating() async throws {
        let f = try ReviewedPoolFixture(register: false)
        try await f.assertError(.runtimeCallUnavailable)
    }

    func testExistingPoolDoesNotRequireCreationCapability() async throws {
        let f = try ReviewedPoolFixture(calls: ["deposit_liquidity"], register: false); f.upstream.available = .success([f.pool()])
        let service = try f.service(); let result = try await service.submit(liquidityOperation: f.supply())
        XCTAssertEqual(result, "0xreviewed-pool")
    }

    func testMissingExactBalanceCannotBeTreatedAsZeroOrSufficient() async throws {
        let f = try ReviewedPoolFixture(); try f.setBalance("token", amount: nil)
        try await f.assertError(.balanceUnavailable)
    }

    func testWithdrawalCannotUseMissingAccountPosition() async throws {
        let f = try ReviewedPoolFixture(); f.upstream.available = .success([f.pool()])
        try await f.assertError(.positionUnavailable, operation: f.withdraw())
    }

    func testWithdrawalCannotExceedCurrentPosition() async throws {
        let f = try ReviewedPoolFixture(); f.addPosition(base: 2)
        try await f.assertError(.insufficientPosition, operation: f.withdraw())
    }

    func testWithdrawalRequiresAuthoritativeIssuance() async throws {
        let f = try ReviewedPoolFixture(); f.addPosition(); f.storage.issuance = .success([:])
        try await f.assertError(.positionUnavailable, operation: f.withdraw())
    }

    func testCancelledBalanceReadPropagatesCancellation() async throws {
        let f = try ReviewedPoolFixture(); f.balances.failure = CancellationError(); let service = try f.service()
        do { _ = try await service.submit(liquidityOperation: f.supply()); XCTFail("Cancelled review must not submit") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(f.extrinsic.submissions.isEmpty)
    }

    func testCancellationWhileEstimatingCannotReachSigning() async throws {
        let f = try ReviewedPoolFixture(); let service = try f.service()
        let estimating = expectation(description: "First fee request suspended")
        f.extrinsic.holdEstimate = 1; f.extrinsic.onEstimate = { _ in estimating.fulfill() }
        let task = Task { try await service.submit(liquidityOperation: f.supply()) }
        await fulfillment(of: [estimating], timeout: 2)
        task.cancel(); f.extrinsic.onEstimate = nil; f.extrinsic.releaseFee()
        switch await task.result {
        case .success: XCTFail("Cancelled review must never submit")
        case let .failure(error): XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(f.extrinsic.submissions.isEmpty)
    }
}
