import XCTest
@testable import fearless

/// These are independent baseline-safe hypotheses, not claimed fixed by the depositor repair.
@MainActor
final class PoolCreateConfirmOrderingTests: XCTestCase {
    private func fixture() throws -> PoolCreateConfirmContractFixture {
        let setup = try PoolCreateContractFixture()
        try setup.ready()
        setup.presenter.createDidTapped()
        return try PoolCreateConfirmContractFixture(
            createData: XCTUnwrap(setup.router.confirmations.last), funding: setup.wallet
        )
    }

    func testMembershipBeforeSubmissionHashCompletesWhenTheHashArrives() throws {
        let fixture = try fixture()
        fixture.presenter.didTapConfirmButton()
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertTrue(fixture.router.completions.isEmpty)
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "created-hash")
    }

    func testMembershipInAnotherPoolCannotCompleteThisCreation() throws {
        let fixture = try fixture()
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member(poolId: 17)))
        XCTAssertTrue(fixture.router.completions.isEmpty)
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member(poolId: 18)))
        XCTAssertEqual(fixture.router.completions.count, 1)
    }

    func testRepeatedMembershipDoesNotPresentCreationCompletionTwice() throws {
        let fixture = try fixture()
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertEqual(fixture.router.completions.count, 1)
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertEqual(fixture.router.completions.count, 1)
    }
}
