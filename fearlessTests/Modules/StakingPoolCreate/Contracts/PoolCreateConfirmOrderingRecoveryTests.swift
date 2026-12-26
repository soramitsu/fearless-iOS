import Foundation
import XCTest
@testable import fearless

@MainActor
final class PoolCreateConfirmOrderingRecoveryTests: XCTestCase {
    private func fixture() throws -> PoolCreateConfirmContractFixture {
        let setup = try PoolCreateContractFixture()
        try setup.ready()
        setup.presenter.createDidTapped()
        return try PoolCreateConfirmContractFixture(
            createData: XCTUnwrap(setup.router.confirmations.last), funding: setup.wallet
        )
    }

    func testNilMembershipReplacesAnEarlierMatchingSnapshotBeforeTheHash() throws {
        let fixture = try fixture()
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        fixture.presenter.didReceive(stakingPoolMembers: .success(nil))
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        XCTAssertTrue(fixture.router.completions.isEmpty)

        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "created-hash")
    }

    func testForeignMembershipReplacesAnEarlierMatchingSnapshotBeforeTheHash() throws {
        let fixture = try fixture()
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member(poolId: 17)))
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        XCTAssertTrue(fixture.router.completions.isEmpty)

        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member(poolId: 18)))
        XCTAssertEqual(fixture.router.completions.count, 1)
    }

    func testLateHashesMembershipAndErrorsCannotReplaceTheCompletedCreation() throws {
        let fixture = try fixture()
        fixture.presenter.didReceive(extrinsicResult: .success("first-hash"))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        let starts = fixture.view.starts
        let stops = fixture.view.stops

        fixture.presenter.didReceive(extrinsicResult: .success("duplicate-hash"))
        fixture.presenter.didReceive(stakingPoolMembers: .success(nil))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member(poolId: 17)))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        fixture.presenter.didReceive(stakingPoolMembers: .failure(URLError(.timedOut)))
        fixture.presenter.didReceive(extrinsicResult: .failure(URLError(.networkConnectionLost)))
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "first-hash")
        XCTAssertTrue(fixture.router.errors.isEmpty)
        XCTAssertEqual(fixture.view.starts, starts)
        XCTAssertEqual(fixture.view.stops, stops)
    }

    func testCompletionRouterReentryCannotPresentTheSameCreationTwice() throws {
        let fixture = try fixture()
        let presenter = fixture.presenter
        let member = try fixture.member()
        var callbacks = 0
        fixture.router.completionObserver = { [weak presenter] in
            callbacks += 1
            // Bound reentry even on the original implementation: no recursive test trap.
            guard callbacks == 1 else { return }
            presenter?.didReceive(extrinsicResult: .success("reentrant-hash"))
            presenter?.didReceive(stakingPoolMembers: .success(member))
        }
        defer { fixture.router.completionObserver = nil }

        presenter.didReceive(extrinsicResult: .success("first-hash"))
        presenter.didReceive(stakingPoolMembers: .success(member))
        XCTAssertEqual(callbacks, 1)
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "first-hash")
    }

    func testMembershipFailureAndNilSnapshotCanRecoverWithoutPrematureCompletion() throws {
        let fixture = try fixture()
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        fixture.presenter.didReceive(stakingPoolMembers: .failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertTrue(fixture.router.completions.isEmpty)
        fixture.presenter.didReceive(stakingPoolMembers: .success(nil))
        XCTAssertTrue(fixture.router.completions.isEmpty)

        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "created-hash")
    }
}
