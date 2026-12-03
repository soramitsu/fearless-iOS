import BigInt
import RobinHood
import XCTest
@testable import fearless

final class RewardDestInteractorSetupTests: XCTestCase {
    func testMissingWalletStillLoadsCalculatorAndInstallsFeeDelegate() throws {
        let fixture = RewardDestInteractorFixture(hasAccount: false)
        XCTAssertNil(fixture.wallet.fetch(for: fixture.asset.chain.accountRequest()))
        fixture.interactor.setup()
        XCTAssertEqual(fixture.calculator.setups, 1); XCTAssertEqual(fixture.calculator.fetches, 1)
        XCTAssertTrue(fixture.local.requests.isEmpty); XCTAssertTrue(fixture.fee.delegate === fixture.interactor)
        fixture.manager.execute(); fixture.flush()
        XCTAssertNotNil(try XCTUnwrap(fixture.output.calculators.last).get())
        XCTAssertEqual(fixture.output.calculatorThreads, [true])
    }

    func testCalculatorFailureIsDeliveredOnMainAndRetryCanRecover() throws {
        let fixture = RewardDestInteractorFixture(hasAccount: false); fixture.calculator.failure = fixture.failure
        fixture.interactor.setup(); fixture.manager.execute(); fixture.flush()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.calculators.last).get())
        fixture.calculator.failure = nil; fixture.interactor.setup(); fixture.manager.execute(); fixture.flush()
        XCTAssertNotNil(try XCTUnwrap(fixture.output.calculators.last).get())
        XCTAssertEqual(fixture.output.calculatorThreads, [true, true])
    }

    func testReleasedInteractorDoesNotDeliverQueuedCalculatorResult() throws {
        let fixture = RewardDestInteractorFixture(hasAccount: false)
        fixture.interactor.setup()
        weak var released = fixture.interactor
        fixture.interactor = nil; XCTAssertNil(released)
        fixture.manager.execute(); fixture.flush(); XCTAssertTrue(fixture.output.calculators.isEmpty)
    }

    func testValidStashSubscribesLedgerByControllerAndPayeeAndNominationByStash() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        XCTAssertEqual(fixture.balance.resetCount, 1)
        XCTAssertEqual(fixture.local.requests.map(\.kind), ["Ledger", "Payee", "Nomination"])
        XCTAssertEqual(
            fixture.local.requests.map(\.account),
            [
                try fixture.account(fixture.other).accountId,
                try fixture.account().accountId,
                try fixture.account().accountId
            ]
        )
        XCTAssertEqual(fixture.accountOperations.count, 2)
        try fixture.completeAccounts(0, result: .success([fixture.wallet, fixture.other]))
        try fixture.completeAccounts(1, result: .success([fixture.wallet, fixture.other]))
        XCTAssertEqual(try XCTUnwrap(fixture.output.stashes.last).get()?.walletId, fixture.wallet.metaId)
        XCTAssertEqual(try XCTUnwrap(fixture.output.controllers.last).get()?.walletId, fixture.other.metaId)
        XCTAssertNotNil(fixture.interactor.extrinsicService)
    }

    func testNilStashRemovesDependentObserversAndClearsTheirOutputs() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handleStashItem(result: .success(nil), for: "observer")
        XCTAssertEqual(fixture.balance.resetCount, 2)
        XCTAssertNil(fixture.local.ledger.observer); XCTAssertNil(
            fixture.local.payee
                .observer
        ); XCTAssertNil(fixture.local.nomination.observer)
        XCTAssertNil(try XCTUnwrap(fixture.output.ledgers.last).get())
        XCTAssertNil(try XCTUnwrap(fixture.output.balances.last).get())
        XCTAssertNil(try XCTUnwrap(fixture.output.destinations.last).get())
        XCTAssertNil(try XCTUnwrap(fixture.output.nominations.last).get())
        XCTAssertNil(try XCTUnwrap(fixture.output.controllers.last).get())
    }

    func testInvalidStashAddressDoesNotStartWalletLookups() throws {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.handleStashItem(
            result: .success(StashItem(stash: "invalid", controller: "invalid")),
            for: "observer"
        )
        XCTAssertTrue(fixture.accountOperations.isEmpty); XCTAssertTrue(fixture.local.requests.isEmpty)
        XCTAssertNil(try XCTUnwrap(fixture.output.controllers.last).get())
    }

    func testStashFailureReachesAllDependentOutputs() {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.handleStashItem(result: .failure(fixture.failure), for: "observer")
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.stashItems.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.controllers.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.ledgers.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.balances.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.destinations.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.nominations.last).get())
    }

    func testPayoutWalletFetchReturnsRealChainAccountsAndPropagatesFailure() throws {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.fetchPayoutAccounts(); try fixture
            .completeAccounts(0, result: .success([fixture.wallet, fixture.other]))
        XCTAssertEqual(
            try XCTUnwrap(fixture.output.accounts.last).get().map(\.walletId),
            [fixture.wallet.metaId, fixture.other.metaId]
        )
        fixture.interactor.fetchPayoutAccounts(); try fixture
            .completeAccounts(1, result: .failure(fixture.failure))
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.accounts.last).get())
    }

    func testLedgerNominationAndBalanceCallbacksPreserveDeletionAndFailure() throws {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.handleLedgerInfo(
            result: .success(nil),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        fixture.interactor.handleNomination(
            result: .failure(fixture.failure),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 321)),
            accountId: Data(),
            chainAsset: fixture.asset
        )
        XCTAssertNil(try XCTUnwrap(fixture.output.ledgers.last).get())
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.nominations.last).get())
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 321)
    }
}
