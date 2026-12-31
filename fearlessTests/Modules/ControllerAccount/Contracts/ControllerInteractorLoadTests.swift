import RobinHood
import XCTest
@testable import fearless

final class ControllerInteractorLoadTests: XCTestCase {
    func testSetupWithoutChainAccountStillLoadsAvailableAccountsAndInstallsFeeDelegate() throws {
        let f = try ControllerInteractorFixture(hasAccount: false)
        f.interactor.setup()
        XCTAssertTrue(f.fee.delegate === f.interactor)
        XCTAssertEqual(f.accountOperations.count, 1)
        try f.completeAccounts(0, result: .success([f.wallet, f.other]))
        XCTAssertEqual(try XCTUnwrap(f.output.accounts.last).get().map(\.walletId), [f.other.metaId])
        XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testWalletRepositoryFailureReachesAccountList() throws {
        let f = try ControllerInteractorFixture(hasAccount: false)
        f.interactor.setup(); try f.completeAccounts(0, result: .failure(f.failure))
        XCTAssertThrowsError(try XCTUnwrap(f.output.accounts.last).get()) { XCTAssertEqual($0 as NSError, f.failure) }
    }

    func testReleasedInteractorDoesNotPublishQueuedAccountList() throws {
        let f = try ControllerInteractorFixture(hasAccount: false)
        f.interactor.setup(); weak var owner = f.interactor; f.interactor = nil
        XCTAssertNil(owner); try f.completeAccounts(0, result: .success([f.other]))
        XCTAssertTrue(f.output.accounts.isEmpty)
    }

    func testStashResolvesBothDistinctWalletsAndSubscribesItsBalance() throws {
        let f = try ControllerInteractorFixture(); try f.bind()
        XCTAssertEqual(f.accountOperations.count, 2)
        XCTAssertEqual(f.balance.accountIds, try [f.account().accountId])
        try f.completeAccounts(0, result: .success([f.wallet, f.other]))
        try f.completeAccounts(1, result: .success([f.wallet, f.other]))
        XCTAssertEqual(try XCTUnwrap(f.output.stashes.last).get()?.walletId, f.wallet.metaId)
        XCTAssertEqual(try XCTUnwrap(f.output.controllers.last).get()?.walletId, f.other.metaId)
        XCTAssertEqual(f.calls.controllers, try [f.address(), f.address(f.other)])
    }

    func testStashLookupFailureDoesNotCreateFeeRequest() throws {
        let f = try ControllerInteractorFixture(); try f.bind()
        try f.completeAccounts(0, result: .failure(f.failure))
        XCTAssertThrowsError(try XCTUnwrap(f.output.stashes.last).get())
        XCTAssertTrue(f.fee.requests.isEmpty)
    }

    func testControllerLookupFailureDoesNotEstimateItsFee() throws {
        let f = try ControllerInteractorFixture(); try f.bind()
        try f.completeAccounts(1, result: .failure(f.failure))
        XCTAssertThrowsError(try XCTUnwrap(f.output.controllers.last).get())
        XCTAssertTrue(f.fee.requests.isEmpty)
    }

    func testStashDeletionIsPublishedWithoutStartingWalletLookups() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.handleStashItem(result: .success(nil), for: f.address())
        XCTAssertNil(try XCTUnwrap(f.output.items.last).get()); XCTAssertTrue(f.accountOperations.isEmpty)
    }

    func testStashProviderFailureIsPublished() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.handleStashItem(result: .failure(f.failure), for: f.address())
        XCTAssertThrowsError(try XCTUnwrap(f.output.items.last).get()) { XCTAssertEqual($0 as NSError, f.failure) }
    }

    func testAccountInfoFetchRejectsInvalidAddressBeforeEnqueueing() throws {
        let f = try ControllerInteractorFixture()
        f.interactor.fetchControllerAccountInfo(controllerAddress: "invalid address")
        XCTAssertTrue(f.manager.batches.isEmpty)
        XCTAssertEqual(f.output.balances.last?.0, "invalid address")
        XCTAssertThrowsError(try XCTUnwrap(f.output.balances.last?.1).get())
    }

    func testLedgerFetchRejectsInvalidAddressBeforeEnqueueing() throws {
        let f = try ControllerInteractorFixture()
        f.interactor.fetchLedger(controllerAddress: "invalid address")
        XCTAssertTrue(f.manager.batches.isEmpty); XCTAssertThrowsError(try XCTUnwrap(f.output.ledgers.last).get())
    }

    func testAccountFetchUsesControllerKeyAndPreservesAbsentStorage() throws {
        let f = try ControllerInteractorFixture(); let address = try f.address(f.other)
        f.interactor.fetchControllerAccountInfo(controllerAddress: address)
        f.manager.execute(); f.flush()
        XCTAssertEqual(f.storage.accountParameters, try [f.account(f.other).accountId])
        XCTAssertEqual(f.storage.requestedPaths, [.account])
        XCTAssertEqual(f.output.balances.last?.0, address)
        XCTAssertNil(try XCTUnwrap(f.output.balances.last?.1).get())
        XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testAccountFetchReportsStorageFailureOnMain() throws {
        let f = try ControllerInteractorFixture(); f.storage.failure = f.failure
        try f.interactor.fetchControllerAccountInfo(controllerAddress: f.address())
        f.manager.execute(); f.flush()
        XCTAssertThrowsError(try XCTUnwrap(f.output.balances.last?.1).get()) { XCTAssertEqual($0 as NSError, f.failure) }
        XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testAccountFetchReportsRuntimeFailureWithoutQueryingStorage() throws {
        let f = try ControllerInteractorFixture(); f.runtime.failure = f.failure
        try f.interactor.fetchControllerAccountInfo(controllerAddress: f.address())
        f.manager.execute(); f.flush()
        XCTAssertThrowsError(try XCTUnwrap(f.output.balances.last?.1).get())
        XCTAssertTrue(f.storage.requestedPaths.isEmpty)
    }

    func testLedgerFetchUsesControllerKeyAndPreservesAbsentStorage() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.fetchLedger(controllerAddress: f.address(f.other))
        f.manager.execute(); f.flush()
        XCTAssertEqual(f.storage.accountParameters, try [f.account(f.other).accountId])
        XCTAssertEqual(f.storage.requestedPaths, [.stakingLedger])
        XCTAssertNil(try XCTUnwrap(f.output.ledgers.last).get()); XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testLedgerFetchReportsStorageFailureOnMain() throws {
        let f = try ControllerInteractorFixture(); f.storage.failure = f.failure
        try f.interactor.fetchLedger(controllerAddress: f.address())
        f.manager.execute(); f.flush()
        XCTAssertThrowsError(try XCTUnwrap(f.output.ledgers.last).get()) { XCTAssertEqual($0 as NSError, f.failure) }
        XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testLedgerFetchReportsRuntimeFailureWithoutQueryingStorage() throws {
        let f = try ControllerInteractorFixture(); f.runtime.failure = f.failure
        try f.interactor.fetchLedger(controllerAddress: f.address())
        f.manager.execute(); f.flush()
        XCTAssertThrowsError(try XCTUnwrap(f.output.ledgers.last).get())
        XCTAssertTrue(f.storage.requestedPaths.isEmpty)
    }

    func testBalanceSubscriptionPreservesAccountAddressAmountDeletionAndError() throws {
        let f = try ControllerInteractorFixture(); let id = try f.account().accountId
        f.interactor.handleAccountInfo(result: .success(AccountInfo(ethBalance: 345)), accountId: id, chainAsset: f.asset)
        XCTAssertEqual(f.output.balances.last?.0, try f.address())
        XCTAssertEqual(try XCTUnwrap(f.output.balances.last?.1).get()?.data.free, 345)
        f.interactor.handleAccountInfo(result: .success(nil), accountId: id, chainAsset: f.asset)
        XCTAssertNil(try XCTUnwrap(f.output.balances.last?.1).get())
        f.interactor.handleAccountInfo(result: .failure(f.failure), accountId: id, chainAsset: f.asset)
        XCTAssertThrowsError(try XCTUnwrap(f.output.balances.last?.1).get())
    }

    func testLedgerSubscriptionPreservesDeletionAndError() throws {
        let f = try ControllerInteractorFixture()
        f.interactor.handleLedgerInfo(result: .success(nil), accountId: Data(), chainId: f.asset.chain.chainId)
        XCTAssertNil(try XCTUnwrap(f.output.ledgers.last).get())
        f.interactor.handleLedgerInfo(result: .failure(f.failure), accountId: Data(), chainId: f.asset.chain.chainId)
        XCTAssertThrowsError(try XCTUnwrap(f.output.ledgers.last).get())
    }
}
