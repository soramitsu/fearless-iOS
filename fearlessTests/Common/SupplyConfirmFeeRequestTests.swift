import BigInt
import SSFPools
@testable import fearless
import XCTest

@MainActor
final class SupplyConfirmFeeRequestTests: XCTestCase {
    func testOldSuccessCannotReplaceCurrentFee() async {
        let fixture = await twoRequests()
        let current = expectation(description: "current fee")
        fixture.output.didReceiveFee = { XCTAssertEqual($0, 200); current.fulfill() }
        await fixture.operations.finish(amount: 2, result: .success(200))
        await fulfillment(of: [current], timeout: 1)
        let obsolete = expectation(description: "old fee discarded")
        obsolete.isInverted = true
        fixture.output.didReceiveFee = { _ in obsolete.fulfill() }
        await fixture.operations.finish(amount: 1, result: .success(100))
        await fulfillment(of: [obsolete], timeout: 0.1)
    }

    func testOldErrorCannotInvalidateCurrentFee() async {
        let fixture = await twoRequests()
        let current = expectation(description: "current fee")
        fixture.output.didReceiveFee = { _ in current.fulfill() }
        await fixture.operations.finish(amount: 2, result: .success(200))
        await fulfillment(of: [current], timeout: 1)
        let obsolete = expectation(description: "old error discarded")
        obsolete.isInverted = true
        fixture.output.didReceiveFeeError = { _ in obsolete.fulfill() }
        await fixture.operations.finish(amount: 1, result: .failure(CommonError.internal))
        await fulfillment(of: [obsolete], timeout: 0.1)
    }

    func testCurrentSuccessDeliversOnMainThread() async {
        let fixture = await oneRequest()
        let done = expectation(description: "fee delivered")
        fixture.output.didReceiveFee = { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, 123)
            done.fulfill()
        }
        await fixture.operations.finish(amount: 1, result: .success(123))
        await fulfillment(of: [done], timeout: 1)
    }

    func testCurrentFailureDeliversOnMainThread() async {
        let fixture = await oneRequest()
        let done = expectation(description: "error delivered")
        fixture.output.didReceiveFeeError = { _ in XCTAssertTrue(Thread.isMainThread); done.fulfill() }
        await fixture.operations.finish(amount: 1, result: .failure(CommonError.internal))
        await fulfillment(of: [done], timeout: 1)
    }

    func testCancelledFeeIsNotDisplayedAsFailure() async {
        let fixture = await oneRequest()
        let error = expectation(description: "cancellation stays silent")
        error.isInverted = true
        fixture.output.didReceiveFeeError = { _ in error.fulfill() }
        await fixture.operations.finish(amount: 1, result: .failure(CancellationError()))
        await fulfillment(of: [error], timeout: 0.1)
    }

    private func oneRequest() async -> SupplyConfirmFeeRequestFixture {
        let fixture = SupplyConfirmFeeRequestFixture()
        fixture.interactor.setup(with: fixture.output)
        let requested = expectation(description: "one fee requested")
        await fixture.operations.setRequestHandler { requested.fulfill() }
        fixture.interactor.estimateFee(supplyLiquidityInfo: fixture.info(1))
        await fulfillment(of: [requested], timeout: 1)
        return fixture
    }

    private func twoRequests() async -> SupplyConfirmFeeRequestFixture {
        let fixture = await oneRequest()
        let requested = expectation(description: "second fee requested")
        await fixture.operations.setRequestHandler { requested.fulfill() }
        fixture.interactor.estimateFee(supplyLiquidityInfo: fixture.info(2))
        await fulfillment(of: [requested], timeout: 1)
        return fixture
    }
}
