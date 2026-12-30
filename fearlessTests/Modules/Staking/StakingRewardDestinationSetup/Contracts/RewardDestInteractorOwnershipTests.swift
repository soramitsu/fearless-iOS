import XCTest
@testable import fearless

final class RewardDestInteractorOwnershipTests: XCTestCase {
    func testOlderFeeCompletionCannotReplaceTheCurrentDestinationFee() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind(); fixture.installService()
        fixture.interactor.estimateFee(rewardDestination: .restake)
        let old = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.estimateFee(rewardDestination: .payout(account: try fixture.stash().stash))
        let current = try XCTUnwrap(fixture.fee.requests.last?.id); XCTAssertNotEqual(old, current)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)), for: current)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)), for: old)
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.output.fees.last).get().fee, "200")
    }

    func testOlderPayeeLookupCannotOverwriteNewerRestake() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handlePayee(
            result: .success(.controller),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        fixture.interactor.handlePayee(
            result: .success(.staked),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        let count = fixture.output.destinations.count
        try fixture.completeAccounts(2, result: .success([fixture.other]))
        XCTAssertEqual(fixture.output.destinations.count, count)
        XCTAssertEqual(try XCTUnwrap(fixture.output.destinations.last).get()?.accountAddress, .restake)
    }

    func testOldStashLookupsCannotRepopulateStateAfterStashDeletion() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handleStashItem(result: .success(nil), for: "observer")
        let controllers = fixture.output.controllers.count
        let stashes = fixture.output.stashes.count
        try fixture.completeAccounts(0, result: .success([fixture.wallet]))
        try fixture.completeAccounts(1, result: .success([fixture.other]))
        XCTAssertEqual(fixture.output.controllers.count, controllers)
        XCTAssertEqual(fixture.output.stashes.count, stashes)
        XCTAssertNil(fixture.interactor.extrinsicService)
    }

    func testReplacingStashRejectsOldLookupAfterNewWalletResult() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handleStashItem(result: .success(try fixture.stash(reversed: true)), for: "observer")
        try fixture.completeAccounts(2, result: .success([fixture.other]))
        let count = fixture.output.stashes.count
        try fixture.completeAccounts(0, result: .success([fixture.wallet]))
        XCTAssertEqual(fixture.output.stashes.count, count)
        XCTAssertEqual(try XCTUnwrap(fixture.output.stashes.last).get()?.walletId, fixture.other.metaId)
    }

    func testStashFailureInvalidatesOutstandingLookups() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handleStashItem(result: .failure(fixture.failure), for: "observer")
        let count = fixture.output.controllers.count
        try fixture.completeAccounts(1, result: .success([fixture.other]))
        XCTAssertEqual(fixture.output.controllers.count, count)
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.controllers.last).get())
    }

    func testFeeCompletionAfterStashDeletionIsIgnored() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind(); fixture.installService()
        fixture.interactor.estimateFee(rewardDestination: .restake)
        let id = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.handleStashItem(result: .success(nil), for: "observer")
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)), for: id)
        XCTAssertTrue(fixture.output.fees.isEmpty)
    }
}
