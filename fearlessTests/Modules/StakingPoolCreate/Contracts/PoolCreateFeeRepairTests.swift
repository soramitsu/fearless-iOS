import XCTest
@testable import fearless

@MainActor
final class PoolCreateFeeRepairTests: XCTestCase {
    func testPercentageFeeFailurePublishesPendingAmountAndRecoveryUsesTheFreshFee() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 98)
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        XCTAssertNil(fixture.view.latestFee)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 99)
        let requests = fixture.input.estimates.count
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.input.estimates.count, requests + 1)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 9900)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertNotNil(fixture.view.latestFee)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 97)
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.last?.amount, 97)
    }
}
