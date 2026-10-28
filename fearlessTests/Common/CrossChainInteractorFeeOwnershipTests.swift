import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrossChainInteractorFeeOwnershipTests: XCTestCase {
    func testCurrentRequestUsesExactRouteAccountAndAssetPrecision() async throws {
        let fixture = try CrossChainInteractorFixture(); defer { fixture.finish() }
        await fixture.setup(self); await fixture.request(2, test: self)
        let request = try XCTUnwrap(fixture.service.requests.first)
        XCTAssertEqual(request.amount, BigUInt(2) * BigUInt(10).power(18))
        XCTAssertEqual(request.source, fixture.form.origin.chain.chainId)
        XCTAssertEqual(request.destination, fixture.form.destination.chainId)
        XCTAssertEqual(request.symbol, "DOT")
        XCTAssertEqual(
            request.account,
            fixture.form.wallet.fetch(for: fixture.form.destination.accountRequest())?.accountId
        )
        let delivered = expectation(description: "Current origin delivered")
        fixture.output.originDelivered = { delivered.fulfill() }
        fixture.service.finishOrigin(0, fixture.origin(10))
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(try fixture.output.origins.first?.get().fee, "10")
    }

    func testOldOriginSuccessCannotOverwriteCurrentQuote() async throws { try await originReplacement(fails: false) }
    func testOldOriginErrorCannotEraseCurrentQuote() async throws { try await originReplacement(fails: true) }
    private func originReplacement(fails: Bool) async throws {
        let fixture = try CrossChainInteractorFixture(); defer { fixture.finish() }
        await fixture.setup(self); await fixture.request(1, test: self); await fixture.request(2, test: self)
        let current = expectation(description: "Current origin delivered")
        fixture.output.originDelivered = { current.fulfill() }; fixture.service.finishOrigin(1, fixture.origin(20))
        await fulfillment(of: [current], timeout: 2)
        let stale = expectation(description: "Old origin ignored"); stale.isInverted = true
        fixture.output.originDelivered = { stale.fulfill() }
        fixture.service.finishOrigin(0, fails ? .failure(URLError(.timedOut)) : fixture.origin(10))
        await fulfillment(of: [stale], timeout: 0.15)
        XCTAssertEqual(fixture.output.origins.count, 1)
        XCTAssertEqual(try fixture.output.origins.first?.get().fee, "20")
    }

    func testOldDestinationSuccessCannotOverwriteCurrentQuote() async throws {
        try await destinationReplacement(fails: false)
    }

    func testOldDestinationErrorCannotEraseCurrentQuote() async throws { try await destinationReplacement(fails: true) }
    private func destinationReplacement(fails: Bool) async throws {
        let fixture = try CrossChainInteractorFixture(); defer { fixture.finish() }
        await fixture.setup(self); await fixture.request(1, test: self); await fixture.request(2, test: self)
        let current = expectation(description: "Current destination delivered")
        fixture.output.destinationDelivered = { current.fulfill() }
        fixture.service.finishDestination(1, try fixture.destination(20))
        await fulfillment(of: [current], timeout: 2)
        let stale = expectation(description: "Old destination ignored"); stale.isInverted = true
        fixture.output.destinationDelivered = { stale.fulfill() }
        fixture.service.finishDestination(0, try fails ? .failure(URLError(.timedOut)) : fixture.destination(10))
        await fulfillment(of: [stale], timeout: 0.15)
        XCTAssertEqual(fixture.output.destinations.count, 1)
        XCTAssertEqual(try fixture.output.destinations.first?.get().feeInPlanks, BigUInt(20))
    }

    func testClearedOriginInvalidatesBothPendingFees() async throws {
        let fixture = try CrossChainInteractorFixture(); defer { fixture.finish() }
        await fixture.setup(self); await fixture.request(1, test: self)
        fixture.interactor.didReceive(originChainAsset: nil)
        try await rejectPending(fixture)
    }

    func testDestinationChangeInvalidatesBothPendingFees() async throws {
        let fixture = try CrossChainInteractorFixture(); defer { fixture.finish() }
        await fixture.setup(self); await fixture.request(1, test: self)
        fixture.interactor.didReceive(destinationChain: fixture.form.foreignAsset().chain)
        try await rejectPending(fixture)
    }

    private func rejectPending(_ fixture: CrossChainInteractorFixture) async throws {
        let origin = expectation(description: "Obsolete origin fee ignored")
        origin.isInverted = true
        let destination = expectation(description: "Obsolete destination fee ignored")
        destination.isInverted = true
        fixture.output.originDelivered = { origin.fulfill() }
        fixture.output.destinationDelivered = { destination.fulfill() }
        fixture.service.finishOrigin(0, fixture.origin(10))
        fixture.service.finishDestination(0, try fixture.destination(10))
        await fulfillment(of: [origin, destination], timeout: 0.15)
        XCTAssertTrue(fixture.output.origins.isEmpty)
        XCTAssertTrue(fixture.output.destinations.isEmpty)
    }
}
