import BigInt
import XCTest
@testable import fearless

/// Execute only after the checked successor-ID guard is installed; the original create action traps at max.
@MainActor
final class PoolCreatePoolIdBoundaryTests: XCTestCase {
    func testMaximumLastPoolIdBlocksConfirmationAndAValidSnapshotCanRecover() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.didReceiveLastPoolId(UInt32.max)
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)

        fixture.presenter.didReceiveLastPoolId(UInt32.max - 1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.last?.poolId, UInt32.max)
    }

    func testMaximumValidSuccessorPreservesTheDepositorAndSelectedRoot() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        let root = PoolCreateContractFixture.wallet("boundary-root", byte: 9)
        fixture.presenter.selectedWallet(root, for: 2)
        fixture.presenter.didReceiveLastPoolId(UInt32.max - 1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        let data = try XCTUnwrap(fixture.router.confirmations.last)
        XCTAssertEqual(data.poolId, UInt32.max)
        XCTAssertEqual(data.depositor.metaId, fixture.wallet.metaId)
        XCTAssertEqual(data.root.metaId, root.metaId)
        XCTAssertEqual(data.amount, 10)
    }

    func testOverflowInvalidatesPendingFeeAndMaximumSuccessorEstimationCanRecover() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let setup = try fixture.setup()
        let roles = fixture.data().roles
        setup.estimateFee(amount: 1000, poolName: "Boundary", poolId: 17, roles: roles)
        setup.estimateFee(amount: 1000, poolName: "Boundary", poolId: UInt32.max, roles: roles)
        XCTAssertEqual(fixture.proxy.requests.count, 1)
        fixture.proxy.deliver(0, .success(RuntimeDispatchInfo(feeValue: 100)))
        XCTAssertTrue(fixture.output.fees.isEmpty)

        setup.estimateFee(amount: 1000, poolName: "Boundary", poolId: UInt32.max - 1, roles: roles)
        XCTAssertEqual(fixture.proxy.requests.count, 2)
        let builder = try fixture.capture(XCTUnwrap(fixture.proxy.requests.last).1)
        let metadata = try JSONDecoder().decode(SetMetadataCall.self, from: builder.arguments[1])
        XCTAssertEqual(metadata.poolId, String(UInt32.max))
        fixture.proxy.deliver(1, .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try fixture.output.fees[0].get().fee, "200")
    }
}
