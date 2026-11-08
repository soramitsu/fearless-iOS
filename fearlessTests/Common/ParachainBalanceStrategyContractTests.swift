import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ParachainBalanceStrategyContractTests: XCTestCase {
    private func drain() {
        let delivered = expectation(description: "prior main callbacks delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }
    func testSetupSubscribesSelectedDelegatorAndCollatorAndQueuesAllReads() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        XCTAssertEqual(f.output.setups, 1); XCTAssertEqual(f.manager.batches.count, 4)
        XCTAssertEqual(f.local.requests.map(\.kind), ["delegator", "scheduled"])
        XCTAssertEqual(f.local.requests.map(\.account), [f.account, f.owner])
        XCTAssertEqual(f.local.requests.map(\.chain), [f.asset.chain.chainId, f.asset.chain.chainId])
        XCTAssertEqual(f.updating.accounts, [f.owner]); XCTAssertEqual(f.updating.chains, [f.asset.chain.chainId])
        XCTAssertTrue(f.local.delegator.observer === f.strategy); XCTAssertTrue(f.local.scheduled.observer === f.strategy)
        XCTAssertEqual(f.history.requests.first?.0, try f.wallet.fetch(for: f.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(f.history.requests.first?.1, "synthetic-collator")
    }
    func testMissingWalletAccountDoesNotSubscribeOrFetchAnotherDelegator() throws {
        let f = try ParachainBalanceStrategyFixture(hasAccount: false); try f.subject.setup()
        XCTAssertEqual(f.manager.batches.count, 2); XCTAssertEqual(f.local.requests.map(\.kind), ["scheduled"])
        XCTAssertEqual(f.local.requests.first?.account, f.owner); XCTAssertTrue(f.history.requests.isEmpty)
        XCTAssertNil(try f.subject.delegatorStateProvider); XCTAssertEqual(f.output.setups, 1)
    }
    func testAbsentHistoryFactoryStillReadsCurrentBalance() throws {
        let f = try ParachainBalanceStrategyFixture(hasHistory: false); try f.subject.setup()
        XCTAssertEqual(f.manager.batches.count, 3); XCTAssertEqual(f.local.requests.count, 2)
    }
    func testNonStakingAssetDoesNotStartRemoteStakingOwner() throws {
        let f = try ParachainBalanceStrategyFixture(staking: false); try f.subject.setup()
        XCTAssertTrue(f.updating.accounts.isEmpty); XCTAssertEqual(f.output.setups, 1)
    }
    func testRemoteSubscriptionFailureIsLoggedWithoutBlockingLocalReadSetup() throws {
        let f = try ParachainBalanceStrategyFixture(); f.updating.failure = f.error; try f.subject.setup()
        XCTAssertEqual(f.logger.errors.count, 1); XCTAssertEqual(f.manager.batches.count, 4)
        XCTAssertEqual(f.output.setups, 1); XCTAssertEqual(f.local.requests.count, 2)
    }
    func testLocalProviderFailureLeavesNoFalseSubscription() throws {
        let f = try ParachainBalanceStrategyFixture(); f.local.failure = f.error; try f.subject.setup()
        XCTAssertNil(try f.subject.delegatorStateProvider); XCTAssertNil(try f.subject.delegationScheduledRequestsProvider)
        XCTAssertEqual(f.local.requests.count, 2); XCTAssertEqual(f.output.setups, 1)
    }
    func testRefreshReadsCurrentStateWithoutDuplicatingOwnersOrHistory() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup(); try f.subject.refresh()
        XCTAssertEqual(f.manager.batches.count, 7); XCTAssertEqual(f.local.requests.count, 2)
        XCTAssertEqual(f.updating.accounts.count, 1); XCTAssertEqual(f.history.requests.count, 1)
        XCTAssertEqual(f.output.setups, 1)
    }
    func testReleaseClearsTheRemoteOwnerExactlyOnce() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        weak var old = f.strategy; f.strategy = nil
        XCTAssertNil(old); XCTAssertEqual(f.updating.clears, 1)
    }
    func testDelegatorUpdateSelectsOnlyCurrentCollatorAndDeliversOnMain() throws {
        let f = try ParachainBalanceStrategyFixture(); let state = try f.state(owners: [Data(repeating: 3, count: 32), f.owner])
        try f.subject.handleDelegatorState(result: .success(state), chainAsset: f.asset, accountId: f.account); drain()
        XCTAssertEqual(f.output.delegations.count, 1); XCTAssertEqual(f.output.delegations[0]?.owner, f.owner)
        XCTAssertEqual(f.output.delegations[0]?.amount, 500); XCTAssertEqual(f.output.deliveredOnMain, [true])
    }
    func testDelegatorFromAnotherAccountIsIgnored() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegatorState(result: .success(f.state()), chainAsset: f.asset, accountId: f.owner); drain()
        XCTAssertTrue(f.output.delegations.isEmpty)
    }
    func testDelegatorFromAnotherChainIsIgnoredEvenForTheSameAccount() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegatorState(result: .success(f.state()), chainAsset: f.otherAsset, accountId: f.account); drain()
        XCTAssertTrue(f.output.delegations.isEmpty, "A different chain must not replace the selected staking balance")
    }
    func testMissingDelegatorClearsDisplayedDelegation() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegatorState(result: .success(nil), chainAsset: f.asset, accountId: f.account); drain()
        XCTAssertEqual(f.output.delegations.count, 1); XCTAssertNil(f.output.delegations[0])
    }
    func testOtherCollatorDoesNotBecomeSelectedDelegation() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegatorState(result: .success(f.state(owners: [Data(repeating: 3, count: 32)])), chainAsset: f.asset, accountId: f.account); drain()
        XCTAssertEqual(f.output.delegations.count, 1); XCTAssertNil(f.output.delegations[0])
    }
    func testDelegatorFailureLogsAndPreservesPriorDisplay() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegatorState(result: .failure(f.error), chainAsset: f.asset, accountId: f.account); drain()
        XCTAssertEqual(f.logger.errors.count, 1); XCTAssertTrue(f.output.delegations.isEmpty)
    }
    func testScheduledRequestsDeliverForTheCurrentCollatorOnMain() throws {
        let f = try ParachainBalanceStrategyFixture(); let request = try f.request()
        try f.subject.handleDelegationScheduledRequests(result: .success([request]), chainAsset: f.asset, accountId: f.owner); drain()
        XCTAssertEqual(f.output.requests.count, 1); XCTAssertEqual(f.output.requests[0]?.first?.delegator, f.account)
        XCTAssertEqual(f.output.deliveredOnMain, [true])
    }
    func testScheduledRequestsFromAnotherCollatorAreIgnored() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegationScheduledRequests(result: .success([f.request()]), chainAsset: f.asset, accountId: f.account); drain()
        XCTAssertTrue(f.output.requests.isEmpty)
    }
    func testScheduledRequestsFromAnotherChainAreIgnored() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegationScheduledRequests(result: .success([f.request()]), chainAsset: f.otherAsset, accountId: f.owner); drain()
        XCTAssertTrue(f.output.requests.isEmpty, "Foreign chain requests must not replace the selected collator")
    }
    func testScheduledRequestRemovalClearsDisplay() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegationScheduledRequests(result: .success(nil), chainAsset: f.asset, accountId: f.owner); drain()
        XCTAssertEqual(f.output.requests.count, 1); XCTAssertNil(f.output.requests[0])
    }
    func testScheduledFailureLogsWithoutPublishingSuccessfulEmptyState() throws {
        let f = try ParachainBalanceStrategyFixture()
        try f.subject.handleDelegationScheduledRequests(result: .failure(f.error), chainAsset: f.asset, accountId: f.owner); drain()
        XCTAssertEqual(f.logger.errors.count, 1); XCTAssertTrue(f.output.requests.isEmpty)
    }
    func testFetchedDelegatorSelectsWalletAddressAndCurrentCollator() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        let address = try XCTUnwrap(f.wallet.fetch(for: f.asset.chain.accountRequest())?.toAddress())
        try f.complete([String: ParachainStakingDelegatorState]?.self, .success([address: f.state()]))
        drain(); XCTAssertEqual(f.output.delegations.count, 1); XCTAssertEqual(f.output.delegations[0]?.owner, f.owner)
    }
    func testFetchedOtherAddressDoesNotBecomeWalletBalance() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete([String: ParachainStakingDelegatorState]?.self, .success(["another-wallet": f.state()]))
        drain(); XCTAssertEqual(f.output.delegations.count, 1); XCTAssertNil(f.output.delegations[0])
    }
    func testFailedDelegatorReadPublishesUnavailableValue() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete([String: ParachainStakingDelegatorState]?.self, .failure(f.error))
        drain(); XCTAssertEqual(f.output.delegations.count, 1); XCTAssertNil(f.output.delegations[0])
    }
    func testFetchedRoundAndMaximumBlockAreDeliveredOnMain() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete(ParachainStakingRoundInfo?.self, .success(f.round()))
        try f.complete(String?.self, .success("4294967295")); drain()
        XCTAssertEqual(f.output.rounds.count, 1); XCTAssertEqual(f.output.rounds[0]?.current, 9)
        XCTAssertEqual(f.output.blocks, [UInt32.max]); XCTAssertEqual(f.output.deliveredOnMain, [true, true])
    }
    func testInvalidBlockValuesNeverPublishOverflowedOrZeroSuccess() throws {
        for raw in ["-1", "4294967296", "not-a-block", ""] {
            let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
            try f.complete(String?.self, .success(raw)); drain()
            XCTAssertTrue(f.output.blocks.isEmpty, raw)
        }
    }
    func testFailedRoundIsReportedAsUnavailableWhileFailedBlockStaysSilent() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete(ParachainStakingRoundInfo?.self, .failure(f.error)); try f.complete(String?.self, .failure(f.error)); drain()
        XCTAssertEqual(f.output.rounds.count, 1); XCTAssertNil(f.output.rounds[0]); XCTAssertTrue(f.output.blocks.isEmpty)
    }
    func testFetchedRequestsAreFlattenedWithoutDroppingEntries() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup(); let request = try f.request()
        try f.complete([String: [ParachainStakingScheduledRequest]]?.self, .success(["a": [request], "b": [request]])); drain()
        XCTAssertEqual(f.output.requests.count, 1); XCTAssertEqual(f.output.requests[0]?.count, 2)
        XCTAssertEqual(f.output.requests[0]?.map(\.delegator), [f.account, f.account])
    }
    func testFailedScheduledReadPublishesUnavailableRequests() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete([String: [ParachainStakingScheduledRequest]]?.self, .failure(f.error)); drain()
        XCTAssertEqual(f.output.requests.count, 1); XCTAssertNil(f.output.requests[0])
    }
    func testHistorySuccessPreservesHistoryObject() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        let history = BalanceHistoryStub(items: [BalanceHistoryItem(blockNumber: 100, amount: 55)])
        try f.complete(DelegatorHistoryResponse.self, .success(history)); drain()
        XCTAssertEqual(f.output.histories.count, 1)
        XCTAssertEqual(f.output.histories[0]?.history(for: "synthetic-collator").first?.amount, 55)
    }
    func testHistoryFailureLogsAndPublishesUnavailableHistory() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup()
        try f.complete(DelegatorHistoryResponse.self, .failure(f.error)); drain()
        XCTAssertEqual(f.output.histories.count, 1); XCTAssertNil(f.output.histories[0]); XCTAssertEqual(f.logger.errors.count, 1)
    }
    func testCompletionAfterOwnerReleaseDoesNotReachFormerOutput() throws {
        let f = try ParachainBalanceStrategyFixture(); try f.subject.setup(); f.strategy = nil
        try f.complete(ParachainStakingRoundInfo?.self, .success(f.round()))
        try f.complete([String: ParachainStakingDelegatorState]?.self, .success([:]))
        try f.complete(DelegatorHistoryResponse.self, .success(BalanceHistoryStub(items: []))); drain()
        XCTAssertTrue(f.output.rounds.isEmpty); XCTAssertTrue(f.output.delegations.isEmpty); XCTAssertTrue(f.output.histories.isEmpty)
        XCTAssertEqual(f.updating.clears, 1)
    }
}
