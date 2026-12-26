import BigInt
import SSFPools
@testable import fearless
import XCTest

@MainActor
final class LiquidityFeeRequestTests: XCTestCase {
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

    func testIssuanceDeliveryUsesMainThread() async {
        let fixture = LiquidityFeeRequestFixture()
        let done = expectation(description: "issuance delivered")
        fixture.output.didReceiveIssuance = { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, 100)
            done.fulfill()
        }
        fixture.interactor.setup(with: fixture.output)
        await fulfillment(of: [done], timeout: 1)
    }

    func testDifferentAccountBalanceIsDiscarded() {
        let fixture = LiquidityFeeRequestFixture()
        fixture.interactor.setup(with: fixture.output)
        var received = 0
        fixture.output.didReceiveBalance = { received += 1 }
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 100)),
            accountId: Data(repeating: 9, count: 32),
            chainAsset: fixture.data.native
        )
        XCTAssertEqual(received, 0)
    }

    func testCurrentAccountBalanceIsAccepted() throws {
        let fixture = LiquidityFeeRequestFixture()
        fixture.interactor.setup(with: fixture.output)
        var received = 0
        fixture.output.didReceiveBalance = { received += 1 }
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 100)),
            accountId: try XCTUnwrap(
                fixture.data.wallet.fetch(for: fixture.data.chain.accountRequest())?
                    .accountId
            ),
            chainAsset: fixture.data.native
        )
        XCTAssertEqual(received, 1)
    }

    func testExplicitCancellationDiscardsHeldSuccess() async {
        let fixture = await oneRequest()
        let obsolete = expectation(description: "cancelled success stays silent")
        obsolete.isInverted = true
        fixture.output.didReceiveFee = { _ in obsolete.fulfill() }
        fixture.interactor.cancelFeeEstimate()
        await fixture.operations.finish(amount: 1, result: .success(100))
        await fulfillment(of: [obsolete], timeout: 0.1)
    }

    func testExplicitCancellationDiscardsHeldFailure() async {
        let fixture = await oneRequest()
        let obsolete = expectation(description: "cancelled failure stays silent")
        obsolete.isInverted = true
        fixture.output.didReceiveFeeError = { _ in obsolete.fulfill() }
        fixture.interactor.cancelFeeEstimate()
        await fixture.operations.finish(amount: 1, result: .failure(CommonError.internal))
        await fulfillment(of: [obsolete], timeout: 0.1)
    }

    private func oneRequest() async -> LiquidityFeeRequestFixture {
        let fixture = LiquidityFeeRequestFixture()
        fixture.interactor.setup(with: fixture.output)
        let requested = expectation(description: "one fee requested")
        await fixture.operations.setRequestHandler { requested.fulfill() }
        fixture.interactor.estimateFee(removeLiquidityInfo: fixture.info(1))
        await fulfillment(of: [requested], timeout: 1)
        return fixture
    }

    private func twoRequests() async -> LiquidityFeeRequestFixture {
        let fixture = await oneRequest()
        let requested = expectation(description: "second fee requested")
        await fixture.operations.setRequestHandler { requested.fulfill() }
        fixture.interactor.estimateFee(removeLiquidityInfo: fixture.info(2))
        await fulfillment(of: [requested], timeout: 1)
        return fixture
    }
}
