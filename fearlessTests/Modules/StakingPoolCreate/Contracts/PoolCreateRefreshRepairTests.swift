import XCTest
@testable import fearless

@MainActor
final class PoolCreateRefreshRepairTests: XCTestCase {
    func testBalanceRefreshReestimatesTheExactDisplayedPercentageAmount() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(1)
        let requests = fixture.input.estimates.count
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 198)
        XCTAssertEqual(fixture.input.estimates.count, requests + 1)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 19800)
    }

    func testBalanceRefreshPreservesAbsoluteEditingWithoutRedundantFeeRequest() throws {
        let fixture = try PoolCreateContractFixture(amount: 10)
        try fixture.ready()
        let inputModels = fixture.view.amounts.count
        let requests = fixture.input.estimates.count
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        XCTAssertEqual(fixture.view.amounts.count, inputModels)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 10)
        XCTAssertEqual(fixture.input.estimates.count, requests)
    }

    func testDepositRefreshPreservesAbsoluteEditingWhileReestimating() throws {
        let fixture = try PoolCreateContractFixture(amount: 10)
        try fixture.ready()
        let inputModels = fixture.view.amounts.count
        let requests = fixture.input.estimates.count
        fixture.presenter.didReceive(existentialDepositResult: .success(200))
        XCTAssertEqual(fixture.view.amounts.count, inputModels)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 10)
        XCTAssertEqual(fixture.input.estimates.count, requests + 1)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 1000)
    }
}
