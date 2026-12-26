import RobinHood
import SSFUtils
import XCTest
@testable import fearless

final class PoolValidatorsLoadingTests: XCTestCase {
    func testSetupSubscribesWalletMemberAndChainEra() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup()
        XCTAssertEqual(f.local.requests.map(\.kind), ["PoolMember", "ActiveEra"])
        XCTAssertEqual(f.local.requests.first?.account, f.wallet.substrateAccountId)
        XCTAssertEqual(f.local.requests.map(\.chain), [f.asset.chain.chainId, f.asset.chain.chainId])
        try f.constant(); XCTAssertEqual(try XCTUnwrap(f.output.constants.last).get(), f.pallet)
    }

    func testMissingWalletStillSubscribesEraAndLoadsConstant() throws {
        let f = PoolValidatorsFixture(hasAccount: false); f.strategy.setup()
        XCTAssertEqual(f.local.requests.map(\.kind), ["ActiveEra"])
        try f.constant(); XCTAssertEqual(try XCTUnwrap(f.output.constants.last).get(), f.pallet)
    }

    func testRefreshReplacesBothProviderObserversAndReloadsConstant() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); f.strategy.refresh()
        XCTAssertEqual(f.local.requests.map(\.kind), ["PoolMember", "ActiveEra", "PoolMember", "ActiveEra"])
        try f.constant(); XCTAssertEqual(f.output.constants.count, 2)
    }

    func testConstantFailureIsPublishedWithoutNominationQuery() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(.failure(f.failure))
        XCTAssertThrowsError(try XCTUnwrap(f.output.constants.last).get()); XCTAssertTrue(f.validators.nominations.isEmpty)
    }

    func testMemberChangeFetchesExactPoolIdAndPublishesMember() throws {
        let f = PoolValidatorsFixture(); try f.receiveMember(49)
        XCTAssertEqual(f.pools.poolIds, ["49"]); XCTAssertEqual((f.output.members.last ?? nil)?.poolId.value, 49)
        XCTAssertTrue(f.output.callbackThreads.allSatisfy { $0 })
    }

    func testMemberFailureIsPublishedOnMain() throws {
        let f = PoolValidatorsFixture()
        f.strategy.handlePoolMember(result: .failure(f.failure), accountId: try f.memberAccountId(), chainId: f.asset.chain.chainId); f.flush()
        XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.failure]); XCTAssertEqual(f.output.callbackThreads, [true])
    }

    func testPoolInfoWaitsForPalletBeforeDerivingStash() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.receiveMember(); try f.finishPool(0, f.pool())
        XCTAssertTrue(f.validators.nominations.isEmpty); try f.constant()
        XCTAssertEqual(f.validators.nominationAccounts, [f.expectedStash]); XCTAssertEqual(f.expectedStash.count, 32)
    }

    func testPalletWaitsForPoolBeforeDerivingStash() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant()
        XCTAssertTrue(f.validators.nominations.isEmpty); try f.receiveMember(); try f.finishPool(0, f.pool())
        XCTAssertEqual(f.validators.nominationAccounts, [f.expectedStash])
    }

    func testMissingPoolIsPublishedWithoutNominationQuery() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.finishPool(0, nil)
        XCTAssertNil(f.output.pools.last ?? nil); XCTAssertTrue(f.validators.nominations.isEmpty)
    }

    func testInvalidPoolIdDoesNotProduceAStash() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.finishPool(0, f.pool("invalid"))
        XCTAssertTrue(f.validators.nominations.isEmpty)
    }

    func testPoolStorageFailureReachesOutput() throws {
        let f = PoolValidatorsFixture(); try f.receiveMember()
        try f.manager.finish(XCTUnwrap(f.poolOperations.first), result: .failure(f.failure)); f.flush()
        XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.failure]); XCTAssertTrue(f.output.pools.isEmpty)
    }

    func testAbsentNominationPublishesEmptyValidatorList() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.finishPool(0, f.pool())
        try f.finishNomination(0, .success(nil))
        XCTAssertNil(f.output.nominations.last ?? nil); XCTAssertTrue(try XCTUnwrap(f.output.models.last).get().allValidators.isEmpty)
    }

    func testNominationFailureIsPublished() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.finishPool(0, f.pool())
        try f.finishNomination(0, .failure(f.failure)); XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.failure])
    }

    func testOldNominationLoadsSelectedValidatorsForDerivedStash() throws {
        let f = PoolValidatorsFixture(); try f.ready()
        XCTAssertEqual(f.validators.selectedRequests.count, 1)
        XCTAssertEqual(f.validators.selectedRequests[0].0, try f.nomination())
        XCTAssertEqual(f.validators.selectedRequests[0].1, try f.expectedStash.toAddress(using: f.asset.chain.chainFormat))
        try f.executeValidators()
        let model = try XCTUnwrap(f.output.models.last).get()
        XCTAssertEqual(model.currentValidators.map(\.address), ["selected"]); XCTAssertTrue(model.pendingValidators.isEmpty)
    }

    func testCurrentEraNominationMergesActiveAndPendingValidatorLists() throws {
        let f = PoolValidatorsFixture(); try f.ready(era: 5, submitted: 5)
        XCTAssertEqual(f.validators.pendingRequests, try [f.nomination().targets])
        XCTAssertEqual(f.validators.activeRequests, try [f.expectedStash.toAddress(using: f.asset.chain.chainFormat)])
        try f.executeValidators()
        let model = try XCTUnwrap(f.output.models.last).get()
        XCTAssertEqual(model.currentValidators.map(\.address), ["active"]); XCTAssertEqual(model.pendingValidators.map(\.address), ["pending"])
    }

    func testValidatorFailureIsDeliveredOnMain() throws {
        let f = PoolValidatorsFixture(); f.validators.failure = f.failure; try f.ready()
        try f.executeValidators()
        XCTAssertThrowsError(try XCTUnwrap(f.output.models.last).get()); XCTAssertTrue(f.output.callbackThreads.allSatisfy { $0 })
    }
}
