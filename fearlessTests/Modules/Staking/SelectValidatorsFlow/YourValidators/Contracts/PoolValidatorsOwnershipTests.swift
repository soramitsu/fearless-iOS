import RobinHood
import XCTest
@testable import fearless

final class PoolValidatorsOwnershipTests: XCTestCase {
    func testForeignMembershipOrEraCannotRetireTheMountedPool() throws {
        let f = PoolValidatorsFixture()
        try f.ready()
        let poolCount = f.output.pools.count
        let errors = f.output.errors.count
        let modelCount = f.output.models.count
        f.strategy.handlePoolMember(result: .success(nil), accountId: Data(repeating: 9, count: 32), chainId: f.asset.chain.chainId)
        f.strategy.handlePoolMember(result: .failure(f.failure), accountId: try f.memberAccountId(), chainId: "other-chain")
        f.strategy.handleActiveEra(result: .success(ActiveEraInfo(index: 99)), chainId: "other-chain")
        f.flush()
        XCTAssertEqual(f.output.pools.count, poolCount)
        XCTAssertEqual(f.output.errors.count, errors)
        try f.finishValidators(0, .success(.empty()))
        XCTAssertEqual(f.output.models.count, modelCount + 1)
    }

    func testMemberDeletionClearsPoolAndValidatorOutputs() throws {
        let f = PoolValidatorsFixture(); try f.ready()
        f.strategy.handlePoolMember(result: .success(nil), accountId: try f.memberAccountId(), chainId: f.asset.chain.chainId); f.flush()
        XCTAssertNil(f.output.members.last ?? nil); XCTAssertNil(f.output.pools.last ?? nil)
        XCTAssertTrue(try XCTUnwrap(f.output.models.last).get().allValidators.isEmpty)
    }

    func testDeletedMembershipRejectsOutstandingPoolLookup() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember()
        f.strategy.handlePoolMember(result: .success(nil), accountId: try f.memberAccountId(), chainId: f.asset.chain.chainId); f.flush()
        let count = f.output.pools.count; try f.finishPool(0, f.pool())
        XCTAssertEqual(f.output.pools.count, count); XCTAssertTrue(f.validators.nominations.isEmpty)
    }

    func testChangedMembershipRejectsPreviousPoolLookup() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.receiveMember(18)
        try f.finishPool(1, f.pool("18")); try f.finishPool(0, f.pool())
        XCTAssertEqual(f.output.pools.compactMap { $0?.id }, ["18"])
        XCTAssertEqual(f.validators.nominations.count, 1)
    }

    func testChangedMembershipRejectsPreviousNominationLookup() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember(); try f.finishPool(0, f.pool())
        try f.receiveMember(18); try f.finishPool(1, f.pool("18"))
        try f.finishNomination(1, .success(nil)); let count = f.output.nominations.count
        try f.finishNomination(0, .success(f.nomination()))
        XCTAssertEqual(f.output.nominations.count, count); XCTAssertNil(f.output.nominations.last ?? nil)
    }

    func testPreviousEraValidatorResultCannotOverwriteCurrentEra() throws {
        let f = PoolValidatorsFixture(); try f.ready(); f.activeEra(8)
        let current = YourValidatorsModel(currentValidators: [SelectedValidatorInfo(address: "current")], pendingValidators: [])
        try f.finishValidators(1, .success(current)); try f.finishValidators(0, .success(.empty()))
        XCTAssertEqual(f.output.models.count, 1)
        XCTAssertEqual(try XCTUnwrap(f.output.models.last).get().currentValidators.map(\.address), ["current"])
    }

    func testPreviousEraValidatorFailureCannotReplaceCurrentEra() throws {
        let f = PoolValidatorsFixture(); try f.ready(); f.activeEra(8)
        try f.finishValidators(1, .success(.empty())); try f.finishValidators(0, .failure(f.failure))
        XCTAssertEqual(f.output.models.count, 1); XCTAssertNoThrow(try XCTUnwrap(f.output.models.last).get())
    }

    func testFailedMembershipInvalidatesOutstandingPoolLookup() throws {
        let f = PoolValidatorsFixture(); f.strategy.setup(); try f.constant(); try f.receiveMember()
        f.strategy.handlePoolMember(result: .failure(f.failure), accountId: try f.memberAccountId(), chainId: f.asset.chain.chainId); f.flush()
        try f.finishPool(0, f.pool())
        XCTAssertTrue(f.validators.nominations.isEmpty); XCTAssertNil(f.output.pools.last ?? nil)
    }

    func testReleasedStrategyDoesNotPublishHeldPoolResult() throws {
        let f = PoolValidatorsFixture(); try f.receiveMember(); weak var owner = f.strategy; f.strategy = nil
        XCTAssertNil(owner); try f.finishPool(0, f.pool())
        XCTAssertTrue(f.output.pools.isEmpty)
    }
}
