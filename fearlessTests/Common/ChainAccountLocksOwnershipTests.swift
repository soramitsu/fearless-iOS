import XCTest
@testable import fearless

@MainActor
final class ChainAccountLocksOwnershipTests: XCTestCase {
    func testOldTotalLocksSuccessIsRejectedAfterWalletChange() async { await verifyOld(.total, result: .success(99)) }
    func testOldTotalLocksErrorIsRejectedAfterWalletChange() async {
        await verifyOld(.total, result: .failure(URLError(.timedOut)))
    }

    func testOldFrozenSuccessIsRejectedAfterWalletChange() async { await verifyOld(.asset, result: .success(99)) }
    func testOldFrozenErrorIsRejectedAfterWalletChange() async {
        await verifyOld(.asset, result: .failure(URLError(.timedOut)))
    }

    func testCurrentTotalLocksSuccessStillDelivers() async { await verifyCurrent(.total, result: .success(99)) }
    func testCurrentFrozenSuccessStillDelivers() async { await verifyCurrent(.asset, result: .success(99)) }
    func testCurrentTotalLocksErrorStillDelivers() async {
        await verifyCurrent(.total, result: .failure(URLError(.timedOut)))
    }

    func testCurrentFrozenErrorStillDelivers() async {
        await verifyCurrent(.asset, result: .failure(URLError(.timedOut)))
    }

    private func verifyOld(_ kind: ChainAccountLocksProbe.Kind, result: Result<Decimal, Error>) async {
        let fixture = ChainAccountDataFixture()
        let probe = ChainAccountLocksProbe(kind)
        defer { probe.gate.finish() }
        fixture.dependencies.locks = probe
        let entered = expectation(description: "Old lock lookup entered")
        probe.gate.onRequest = { if $0 == 0 { entered.fulfill() } }
        fixture.start()
        await fulfillment(of: [entered], timeout: 1)
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.output.locks.removeAll(); fixture.output.frozen.removeAll()
        fixture.output.lockErrors.removeAll(); fixture.output.frozenErrors.removeAll()
        let delivered = deliveryExpectation(fixture, kind: kind, result: result)
        delivered.isInverted = true
        probe.gate.resolve(0, result)
        await fulfillment(of: [delivered], timeout: 0.1)
        if kind == .total {
            XCTAssertFalse(fixture.output.locks.contains(99))
            XCTAssertTrue(fixture.output.lockErrors.isEmpty)
        } else {
            XCTAssertFalse(fixture.output.frozen.contains(99))
            XCTAssertTrue(fixture.output.frozenErrors.isEmpty)
        }
    }

    private func verifyCurrent(_ kind: ChainAccountLocksProbe.Kind, result: Result<Decimal, Error>) async {
        let fixture = ChainAccountDataFixture()
        let probe = ChainAccountLocksProbe(kind)
        defer { probe.gate.finish() }
        fixture.dependencies.locks = probe
        let entered = expectation(description: "Current lock lookup entered")
        probe.gate.onRequest = { if $0 == 0 { entered.fulfill() } }
        fixture.start()
        await fulfillment(of: [entered], timeout: 1)
        let delivered = deliveryExpectation(fixture, kind: kind, result: result)
        probe.gate.resolve(0, result)
        await fulfillment(of: [delivered], timeout: 1)
        switch (kind, result) {
        case (.total, .success): XCTAssertEqual(fixture.output.locks.last, 99)
        case (.asset, .success): XCTAssertEqual(fixture.output.frozen.last, 99)
        case (.total, .failure): XCTAssertEqual((fixture.output.lockErrors.last as? URLError)?.code, .timedOut)
        case (.asset, .failure): XCTAssertEqual((fixture.output.frozenErrors.last as? URLError)?.code, .timedOut)
        }
    }

    private func deliveryExpectation(
        _ fixture: ChainAccountDataFixture,
        kind: ChainAccountLocksProbe.Kind,
        result: Result<Decimal, Error>
    ) -> XCTestExpectation {
        let delivered = expectation(description: "Requested lock result delivered")
        switch (kind, result) {
        case (.total, .success): fixture.output.onLocks = { if $0 == 99 { delivered.fulfill() } }
        case (.asset, .success): fixture.output.onFrozen = { if $0 == 99 { delivered.fulfill() } }
        case (.total, .failure): fixture.output.onLockError = { delivered.fulfill() }
        case (.asset, .failure): fixture.output.onFrozenError = { delivered.fulfill() }
        }
        return delivered
    }
}
