import RobinHood
import BigInt
import SSFUtils
import XCTest
@testable import fearless

final class StakingMainSubscriptionContractTests: XCTestCase {
    func testCurrentBalanceSuccessAndFailureReachTheirOwnChannels() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 1234)),
            accountId: try fixture.account(),
            chainAsset: fixture.asset
        )
        fixture.interactor.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: try fixture.account(),
            chainAsset: fixture.asset
        )
        XCTAssertEqual(fixture.output.balances.compactMap { $0 }.first?.data.free, 1234)
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["balance"])
    }

    func testForeignChainBalanceCannotReplaceCurrentBalance() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 777)),
            accountId: try fixture.account(),
            chainAsset: fixture.other
        )
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testDifferentAssetOnSameChainCannotReplaceCurrentBalance() throws {
        let fixture = try StakingMainFixture()
        let other = StakingMainFixture.makeAsset(chainId: fixture.asset.chain.chainId, symbol: "SECOND", assetId: "1")
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 777)), accountId: try fixture.account(), chainAsset: other
        )
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testForeignWalletBalanceCannotReplaceCurrentBalance() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 777)),
            accountId: Data(repeating: 91, count: 32),
            chainAsset: fixture.asset
        )
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testForeignBalanceErrorDoesNotHideCurrentBalance() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: try fixture.account(),
            chainAsset: fixture.other
        )
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testRetainedOldBalanceHandlerIsIgnoredAfterWalletRoundTrip() throws {
        let fixture = try StakingMainFixture(); fixture.balance.retainHandlers = true
        fixture.interactor.performAccountInfoSubscription()
        let old = try XCTUnwrap(fixture.balance.retainedHandlers.first)
        fixture.select(AccountGenerator.generateMetaAccount()); fixture.select(fixture.wallet)
        old.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 777)),
            accountId: try fixture.account(),
            chainAsset: fixture.asset
        )
        fixture.flush(); XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testNewBalanceHandlerAfterWalletRoundTripAcceptsCurrentValue() throws {
        let fixture = try StakingMainFixture(); fixture.balance.retainHandlers = true
        fixture.interactor.performAccountInfoSubscription()
        fixture.select(AccountGenerator.generateMetaAccount()); fixture.select(fixture.wallet)
        let current = try XCTUnwrap(fixture.balance.retainedHandlers.last)
        current.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 123)),
            accountId: try fixture.account(),
            chainAsset: fixture.asset
        )
        fixture.flush(); XCTAssertEqual(fixture.output.balances.compactMap { $0 }.last?.data.free, 123)
    }

    func testStashUpdatePublishesOnceAndUsesStashControllerIdentities() throws {
        let fixture = try StakingMainFixture(); let item = try fixture.stash()
        fixture.interactor.handleStashItem(result: .success(item), for: try fixture.address())
        XCTAssertEqual(fixture.output.stashes, [item])
        let accountRequests = fixture.local.requests.filter { $0.account != nil }
        XCTAssertEqual(Set(accountRequests.map(\.kind)), ["Ledger", "Nomination", "Validator", "Payee"])
        XCTAssertEqual(accountRequests.first(where: { $0.kind == "Ledger" })?.account, try fixture.account())
        XCTAssertTrue(accountRequests.filter { $0.kind != "Ledger" }.allSatisfy { $0.account == fixture.stashAccount })
    }

    func testSelectedStashCanSubscribeToSeparateControllerLedger() throws {
        let fixture = try StakingMainFixture()
        let controllerId = Data(repeating: 18, count: 32)
        let controller = try AddressFactory.address(for: controllerId, chain: fixture.asset.chain)
        fixture.interactor.handle(stashItem: StashItem(stash: try fixture.address(), controller: controller))
        XCTAssertEqual(fixture.local.requests.first(where: { $0.kind == "Ledger" })?.account, controllerId)
        XCTAssertEqual(fixture.local.requests.first(where: { $0.kind == "Nomination" })?.account, try fixture.account())
        fixture.local.ledger.failure?(fixture.failure)
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["ledgerInfo"])
    }

    func testForeignStashUpdateAndErrorAreIgnored() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleStashItem(result: .success(try fixture.stash()), for: "another-account")
        fixture.interactor.handleStashItem(result: .failure(fixture.failure), for: "another-account")
        XCTAssertTrue(fixture.output.stashes.isEmpty); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentStashFailureUsesStashErrorChannel() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleStashItem(result: .failure(fixture.failure), for: try fixture.address())
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["stashItem"])
    }

    func testStashWithoutRewardIndexerHasKnownZeroReward() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        XCTAssertEqual(fixture.output.rewards.first?.address, try fixture.stash().stash)
        XCTAssertEqual(fixture.output.rewards.first?.amount.decimalValue, 0)
    }

    func testRemovingStashDetachesAllAccountStorageObservers() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        fixture.interactor.handle(stashItem: nil)
        XCTAssertNil(fixture.local.nomination.observer); XCTAssertNil(fixture.local.ledger.observer)
        XCTAssertNil(fixture.local.validator.observer); XCTAssertNil(fixture.local.payee.observer)
        XCTAssertNil(fixture.interactor.controllerAccountProvider)
    }

    func testRetainedOldNominationCallbackCannotClearNewWalletState() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        let old = try XCTUnwrap(fixture.local.nomination.update)
        fixture.select(AccountGenerator.generateMetaAccount()); old([]); fixture.flush()
        XCTAssertTrue(fixture.output.nominations.isEmpty)
    }

    func testRetainedOldNominationErrorIsIgnoredAfterWalletRoundTrip() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        let old = try XCTUnwrap(fixture.local.nomination.failure)
        fixture.select(AccountGenerator.generateMetaAccount()); fixture.select(fixture.wallet)
        fixture.interactor.handle(stashItem: try fixture.stash()); old(fixture.failure); fixture.flush()
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentNominationCallbackCanClearMissingStorageValue() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        let current = try XCTUnwrap(fixture.local.nomination.update); current([]); fixture.flush()
        XCTAssertEqual(fixture.output.nominations.count, 1)
        XCTAssertNil(fixture.output.nominations.last.flatMap { $0 })
    }

    func testCurrentRelayStorageErrorsRetainTheirDistinctChannels() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        fixture.local.ledger.failure?(fixture.failure); fixture.local.nomination.failure?(fixture.failure)
        fixture.local.validator.failure?(fixture.failure); fixture.local.payee.failure?(fixture.failure); fixture
            .flush()
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["ledgerInfo", "nomination", "validator", "payee"])
    }

    func testForeignChainLedgerNominationValidatorAndPayeeErrorsAreIgnored() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        let account = try fixture.account(); let chain = fixture.other.chain.chainId
        fixture.interactor.handleLedgerInfo(result: .failure(fixture.failure), accountId: account, chainId: chain)
        fixture.interactor.handleNomination(result: .failure(fixture.failure), accountId: account, chainId: chain)
        fixture.interactor.handleValidator(result: .failure(fixture.failure), accountId: account, chainId: chain)
        fixture.interactor.handlePayee(result: .failure(fixture.failure), accountId: account, chainId: chain)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testNominatorLimitCallbacksIgnoreOtherChainValues() throws {
        let fixture = try StakingMainFixture(); let other = fixture.other.chain.chainId
        fixture.interactor.handleMinNominatorBond(result: .success(900), chainId: other)
        fixture.interactor.handleCounterForNominators(result: .success(90), chainId: other)
        fixture.interactor.handleMaxNominatorsCount(result: .success(99), chainId: other)
        XCTAssertTrue(fixture.output.minimums.isEmpty); XCTAssertTrue(fixture.output.counts.isEmpty)
        XCTAssertTrue(fixture.output.maximums.isEmpty)
    }

    func testCurrentNominatorLimitCallbacksPreserveValues() throws {
        let fixture = try StakingMainFixture(); let chain = fixture.asset.chain.chainId
        fixture.interactor.handleMinNominatorBond(result: .success(1234), chainId: chain)
        fixture.interactor.handleCounterForNominators(result: .success(17), chainId: chain)
        fixture.interactor.handleMaxNominatorsCount(result: .success(32), chainId: chain)
        XCTAssertEqual(try fixture.output.minimums.last?.get(), 1234)
        XCTAssertEqual(try fixture.output.counts.last?.get(), 17)
        XCTAssertEqual(try fixture.output.maximums.last?.get(), 32)
    }

    func testForeignDelegatorAccountCannotClearCurrentDelegations() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleDelegatorState(
            result: .success(nil),
            chainAsset: fixture.asset,
            accountId: Data(repeating: 92, count: 32)
        )
        XCTAssertTrue(fixture.output.delegations.isEmpty)
    }

    func testCurrentDelegatorAccountCanClearMissingDelegations() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleDelegatorState(
            result: .success(nil),
            chainAsset: fixture.asset,
            accountId: try fixture.account()
        )
        XCTAssertEqual(fixture.output.delegations.count, 1)
    }

    func testForeignAnalyticsAddressDoesNotReplaceCurrentHistory() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleWeaklyRewardAnalytics(
            result: .success([]),
            address: "other",
            url: try XCTUnwrap(URL(string: "https://fixture.invalid"))
        )
        XCTAssertTrue(fixture.output.analytics.isEmpty)
    }

    func testQueuedControllerSuccessAfterStashRemovalCannotRestoreOldController() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        fixture.controllers.drain()
        let operation = try XCTUnwrap(
            fixture.manager.batches.flatMap { $0 }
                .compactMap { $0 as? BaseOperation<[MetaAccountModel]> }.last
        )
        fixture.manager.finish(operation, result: .success([fixture.wallet])); fixture.controllers.drain()
        fixture.interactor.handle(stashItem: nil); fixture.flush()
        XCTAssertTrue(fixture.output.controllers.isEmpty)
    }

    func testQueuedControllerFailureAfterSameWalletStashReplacementIsIgnored() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        fixture.controllers.drain()
        let operation = try XCTUnwrap(
            fixture.manager.batches.flatMap { $0 }
                .compactMap { $0 as? BaseOperation<[MetaAccountModel]> }.last
        )
        fixture.manager.finish(operation, result: .failure(fixture.failure)); fixture.controllers.drain()
        fixture.interactor.handle(stashItem: try fixture.stash()); fixture.flush()
        XCTAssertTrue(fixture.output.controllers.isEmpty)
    }

    func testCurrentControllerInitialResultIsDelivered() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.handle(stashItem: try fixture.stash())
        fixture.controllers.drain()
        let operation = try XCTUnwrap(
            fixture.manager.batches.flatMap { $0 }
                .compactMap { $0 as? BaseOperation<[MetaAccountModel]> }.last
        )
        fixture.manager.finish(operation, result: .success([fixture.wallet])); fixture.controllers.drain(); fixture
            .flush()
        XCTAssertEqual(try fixture.output.controllers.last?.get()?.accountId, try fixture.account())
    }

    func testCurrentAnalyticsFailureRemainsObservable() throws {
        let fixture = try StakingMainFixture()
        fixture.interactor.handleWeaklyRewardAnalytics(
            result: .failure(fixture.failure),
            address: try fixture.address(),
            url: try XCTUnwrap(URL(string: "https://fixture.invalid"))
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.analytics.last).get())
    }
}
