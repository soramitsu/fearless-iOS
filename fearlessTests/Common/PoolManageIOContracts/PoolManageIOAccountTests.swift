import BigInt
import XCTest
@testable import fearless

@MainActor
final class PoolManageIOAccountTests: XCTestCase {
    func testRealAdapterForwardsCurrentAccountBalance() throws {
        let fixture = try PoolManageIOFixture()
        fixture.adapter.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 654)), accountId: fixture.account, chainAsset: fixture.asset
        )
        fixture.flush()
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 654)
    }

    func testCurrentAccountMissingBalanceAndFailureRemainDistinct() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.handleAccountInfo(
            result: .success(nil),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        XCTAssertNil(try XCTUnwrap(fixture.output.balances.last).get())
        fixture.interactor?.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        let result = try XCTUnwrap(fixture.output.balances.last)
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as NSError, fixture.failure) }
    }

    func testForeignAccountCannotReplaceTheSelectedWalletBalance() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 15)),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        let count = fixture.output.balances.count
        fixture.interactor?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 99)),
            accountId: Data(repeating: 9, count: 32),
            chainAsset: fixture.asset
        )
        XCTAssertEqual(fixture.output.balances.count, count)
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 15)
    }

    func testForeignAssetFailureCannotReplaceCurrentBalance() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 15)),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        let count = fixture.output.balances.count
        fixture.interactor?.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainAsset: fixture.other
        )
        XCTAssertEqual(fixture.output.balances.count, count)
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 15)
    }

    func testPoolBalanceRequestUsesTheDerivedPoolAccountAndPublishesValue() throws {
        let fixture = try PoolManageIOFixture()
        let poolAccount = Data(repeating: 11, count: 32)
        fixture.interactor?.fetchPoolBalance(poolAccountId: poolAccount)
        fixture.execute()
        XCTAssertEqual(fixture.accountFactory.accounts, [poolAccount])
        XCTAssertEqual(fixture.output.poolBalances.last??.data.free, 321)
    }

    func testMissingPoolBalanceIsPublishedAsAnExplicitEmptyValue() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolBalance(poolAccountId: Data(repeating: 11, count: 32))
        let operation = try XCTUnwrap(fixture.accountFactory.operations.first)
        fixture.manager.finish(operation, result: .success(nil))
        fixture.flush()
        XCTAssertEqual(fixture.output.poolBalances.count, 1)
        XCTAssertNil(fixture.output.poolBalances[0])
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testPoolBalanceFailureIsReportedInsteadOfMasqueradingAsMissingAccount() throws {
        let fixture = try PoolManageIOFixture()
        fixture.accountFactory.failure = fixture.failure
        fixture.interactor?.fetchPoolBalance(poolAccountId: Data(repeating: 11, count: 32))
        fixture.execute()
        XCTAssertEqual(fixture.output.errors, [fixture.failure])
        XCTAssertTrue(fixture.output.poolBalances.isEmpty)
    }

    func testOldPoolBalanceCannotReplaceTheNewPoolAccountBalance() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolBalance(poolAccountId: Data(repeating: 11, count: 32))
        fixture.interactor?.fetchPoolBalance(poolAccountId: Data(repeating: 12, count: 32))
        fixture.manager.finish(
            fixture.accountFactory.operations[1],
            result: .success(AccountInfo(ethBalance: 200))
        )
        fixture.flush()
        fixture.manager.finish(
            fixture.accountFactory.operations[0],
            result: .success(AccountInfo(ethBalance: 100))
        )
        fixture.flush()
        XCTAssertEqual(fixture.output.poolBalances.compactMap { $0?.data.free }, [200])
    }

    func testNominationRequestUsesPoolStashAndPublishesTargets() throws {
        let fixture = try PoolManageIOFixture()
        let nomination = try PoolManageIOModels.nomination()
        fixture.validators.selected = nomination
        let stash = Data(repeating: 10, count: 32)
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: stash)
        fixture.execute()
        XCTAssertEqual(fixture.validators.accounts, [stash])
        XCTAssertEqual(fixture.output.nominations, [nomination])
    }

    func testMissingNominationClearsTheExistingConsumer() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 10, count: 32))
        fixture.execute()
        XCTAssertEqual(fixture.output.nominations.count, 1)
        XCTAssertNil(fixture.output.nominations[0])
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testNominationFailureReportsOriginalErrorWithoutPublishingEmptyValue() throws {
        let fixture = try PoolManageIOFixture()
        fixture.validators.nominationFailure = fixture.failure
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 10, count: 32))
        fixture.execute()
        XCTAssertEqual(fixture.output.errors, [fixture.failure])
        XCTAssertTrue(fixture.output.nominations.isEmpty)
    }

    func testOldNominationCannotReplaceNewPoolStashNomination() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 10, count: 32))
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 11, count: 32))
        fixture.manager.finish(
            fixture.validators.nominations[1],
            result: .success(try PoolManageIOModels.nomination(8))
        )
        fixture.flush()
        fixture.manager.finish(
            fixture.validators.nominations[0],
            result: .success(try PoolManageIOModels.nomination(5))
        )
        fixture.flush()
        XCTAssertEqual(fixture.output.nominations.compactMap { $0?.submittedIn }, [8])
    }

    func testOldNominationErrorCannotReportAgainstTheNewPoolStash() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 10, count: 32))
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 11, count: 32))
        fixture.manager.finish(
            fixture.validators.nominations[1],
            result: .success(try PoolManageIOModels.nomination(8))
        )
        fixture.flush()
        fixture.manager.finish(fixture.validators.nominations[0], result: .failure(fixture.failure))
        fixture.flush()
        XCTAssertTrue(fixture.output.errors.isEmpty)
        XCTAssertEqual(fixture.output.nominations.last??.submittedIn, 8)
    }

    func testReleasedInteractorCannotReceiveHeldNominationCompletion() throws {
        let fixture = try PoolManageIOFixture()
        fixture.interactor?.fetchPoolNomination(poolStashAccountId: Data(repeating: 10, count: 32))
        let operation = try XCTUnwrap(fixture.validators.nominations.first)
        weak var released = fixture.interactor
        fixture.interactor = nil
        XCTAssertNil(released)
        fixture.manager.finish(operation, result: .success(try PoolManageIOModels.nomination()))
        fixture.flush()
        XCTAssertTrue(fixture.output.nominations.isEmpty)
    }
}
