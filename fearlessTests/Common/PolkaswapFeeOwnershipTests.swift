import XCTest
@testable import fearless

final class PolkaswapFeeOwnershipTests: XCTestCase {
    func testChangingDesiredAmountDoesNotReusePreviousFeeCacheEntry() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate(desired: 2000)
        fixture.estimate(desired: 4000)
        XCTAssertNotEqual(fixture.proxy.identifiers[0], fixture.proxy.identifiers[1])
    }

    func testChangingSlippageAmountDoesNotReusePreviousFeeCacheEntry() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate(slip: 29850)
        fixture.estimate(slip: 29000)
        XCTAssertNotEqual(fixture.proxy.identifiers[0], fixture.proxy.identifiers[1])
    }

    func testPreviousEstimateCannotOverwriteLatestFee() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate(desired: 2000)
        fixture.estimate(desired: 4000)
        fixture.proxy.deliver(index: 1, value: 4)
        fixture.proxy.deliver(index: 0, value: 2)
        XCTAssertEqual(fixture.output.fees.compactMap { try? $0.get().fee }, ["4"])
    }

    func testRoundTripToEarlierAmountCannotReviveEarlierRequest() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate(desired: 2000)
        fixture.estimate(desired: 4000)
        fixture.estimate(desired: 2000)
        fixture.proxy.deliver(index: 0, value: 1)
        XCTAssertTrue(fixture.output.fees.isEmpty)
        fixture.proxy.deliver(index: 2, value: 3)
        XCTAssertEqual(fixture.output.fees.compactMap { try? $0.get().fee }, ["3"])
    }

    func testCurrentEstimateIsDelivered() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate()
        fixture.proxy.deliver(index: 0, value: 2)
        XCTAssertEqual(fixture.output.fees.compactMap { try? $0.get().fee }, ["2"])
    }

    func testPairReplacementInvalidatesPendingFee() {
        let fixture = PolkaswapFeeOwnershipFixture()
        fixture.estimate()
        fixture.interactor.didReceive(fixture.data.from, fixture.data.native)
        fixture.proxy.deliver(index: 0, value: 2)
        XCTAssertTrue(fixture.output.fees.isEmpty)
    }
}
