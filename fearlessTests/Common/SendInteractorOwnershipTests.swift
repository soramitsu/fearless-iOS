import BigInt
import XCTest
@testable import fearless

@MainActor
final class SendInteractorOwnershipTests: XCTestCase {
    func testLatestFeeRequestDeliversItsAmountAndNativeTip() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        let service = SendTransferProbe()
        await fixture.load(asset, service: service, test: self)
        fixture.interactor.estimateFee(for: 125, tip: 7, for: "recipient", chainAsset: asset)
        XCTAssertEqual(service.transfers.last?.amount, 125)
        XCTAssertEqual(service.transfers.last?.tip, 7)
        XCTAssertEqual(service.transfers.last?.receiver, "recipient")
        try XCTUnwrap(service.listeners.last).didReceiveFee(fee: 9)
        await drainMain()
        XCTAssertEqual(try fixture.output.fees.last?.get().fee, "9")
    }

    func testOldSuccessfulFeeCannotReplaceTheNewerQuote() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        let service = SendTransferProbe()
        await fixture.load(asset, service: service, test: self)
        fixture.interactor.estimateFee(for: 1, tip: nil, for: "first", chainAsset: asset)
        fixture.interactor.estimateFee(for: 2, tip: nil, for: "second", chainAsset: asset)
        XCTAssertEqual(service.listeners.count, 2)
        service.listeners[1].didReceiveFee(fee: 20)
        service.listeners[0].didReceiveFee(fee: 10)
        await drainMain()
        XCTAssertEqual(try fixture.output.fees.map { try $0.get().fee }, ["20"])
    }

    func testOldFailedFeeCannotEraseTheNewerQuote() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        let service = SendTransferProbe()
        await fixture.load(asset, service: service, test: self)
        fixture.interactor.estimateFee(for: 1, tip: nil, for: "first", chainAsset: asset)
        fixture.interactor.estimateFee(for: 2, tip: nil, for: "second", chainAsset: asset)
        service.listeners[1].didReceiveFee(fee: 20)
        service.listeners[0].didReceiveFeeError(feeError: URLError(.timedOut))
        await drainMain()
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try fixture.output.fees.first?.get().fee, "20")
    }

    func testAlreadyQueuedFeeIsRejectedWhenAReplacementStarts() async {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        let service = SendTransferProbe()
        await fixture.load(asset, service: service, test: self)
        fixture.interactor.estimateFee(for: 1, tip: nil, for: "first", chainAsset: asset)
        service.listeners[0].didReceiveFee(fee: 10)
        fixture.interactor.estimateFee(for: 2, tip: nil, for: "second", chainAsset: asset)
        await drainMain()
        XCTAssertTrue(fixture.output.fees.isEmpty)
    }

    func testAssetChangeInvalidatesThePreviousFeeBeforeDependenciesFinish() async {
        let fixture = SendInteractorFixture()
        let first = makeAsset("a")
        let second = makeAsset("b")
        let service = SendTransferProbe()
        await fixture.load(first, service: service, test: self)
        fixture.interactor.estimateFee(for: 1, tip: nil, for: "recipient", chainAsset: first)
        await fixture.start(second, test: self)
        service.listeners[0].didReceiveFee(fee: 10)
        await drainMain()
        XCTAssertTrue(fixture.output.fees.isEmpty)
        fixture.provider.finish(
            second,
            dependencies: fixture.dependencies(second, service: SendTransferProbe())
        )
        await drainMain()
    }

    func testNewAssetFeeCannotRunAgainstPreviousAssetDependencies() async {
        let fixture = SendInteractorFixture()
        let first = makeAsset("a")
        let second = makeAsset("b")
        let service = SendTransferProbe()
        await fixture.load(first, service: service, test: self)
        await fixture.start(second, test: self)
        fixture.interactor.estimateFee(for: 1, tip: nil, for: "recipient", chainAsset: second)
        XCTAssertTrue(service.transfers.isEmpty)
        fixture.provider.finish(
            second,
            dependencies: fixture.dependencies(second, service: SendTransferProbe())
        )
        await drainMain()
    }

    func testOldDependencyPreparationCannotReplaceTheNewSelection() async {
        let fixture = SendInteractorFixture()
        let first = makeAsset("a")
        let second = makeAsset("b")
        await fixture.start(first, test: self)
        let currentService = SendTransferProbe()
        await fixture.load(second, service: currentService, test: self)
        let unwanted = expectation(description: "Old dependencies are ignored")
        unwanted.isInverted = true
        fixture.output.onDependencies = { _ in unwanted.fulfill() }
        let previousService = SendTransferProbe()
        fixture.provider.finish(first, dependencies: fixture.dependencies(first, service: previousService))
        await fulfillment(of: [unwanted], timeout: 0.15)
        fixture.output.onDependencies = nil
        fixture.interactor.estimateFee(for: 2, tip: nil, for: "recipient", chainAsset: second)
        XCTAssertEqual(currentService.transfers.count, 1)
        XCTAssertTrue(previousService.transfers.isEmpty)
        XCTAssertEqual(fixture.output.dependencies, [second])
    }

    func testRemovedAssetSubscriptionCannotDeliverItsBalance() async throws {
        let fixture = SendInteractorFixture()
        let first = makeAsset("a")
        let second = makeAsset("b")
        await fixture.load(first, service: SendTransferProbe(), test: self)
        let removedHandler = try XCTUnwrap(fixture.adapter.latestHandler)
        await fixture.load(second, service: SendTransferProbe(), test: self)
        await drainMain()
        fixture.output.balances.removeAll()
        removedHandler.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: try XCTUnwrap(fixture.wallet.substrateAccountId),
            chainAsset: first
        )
        await drainMain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testCurrentAssetSubscriptionStillDeliversItsBalance() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        fixture.output.balances.removeAll()
        let handler = try XCTUnwrap(fixture.adapter.latestHandler)
        handler.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: try XCTUnwrap(fixture.wallet.substrateAccountId),
            chainAsset: asset
        )
        await drainMain()
        XCTAssertEqual(fixture.output.balances, [asset])
    }

    func testLateScamWarningCannotReplaceTheCurrentRecipientResult() async {
        let fixture = SendInteractorFixture()
        await requestScam("first", fixture: fixture)
        await requestScam("second", fixture: fixture)
        await finishScam("second", value: nil, fixture: fixture)
        let unwanted = expectation(description: "Old recipient warning is ignored")
        unwanted.isInverted = true
        fixture.output.onScam = { unwanted.fulfill() }
        fixture.scam.finish("first", value: scam("first"))
        await fulfillment(of: [unwanted], timeout: 0.15)
        XCTAssertEqual(fixture.output.scams.count, 1)
        XCTAssertNil(fixture.output.scams.first.flatMap { $0 })
    }

    func testLateNilScamResultCannotClearTheCurrentWarning() async {
        let fixture = SendInteractorFixture()
        await requestScam("first", fixture: fixture)
        await requestScam("second", fixture: fixture)
        await finishScam("second", value: scam("second"), fixture: fixture)
        let unwanted = expectation(description: "Old empty result is ignored")
        unwanted.isInverted = true
        fixture.output.onScam = { unwanted.fulfill() }
        fixture.scam.finish("first", value: nil)
        await fulfillment(of: [unwanted], timeout: 0.15)
        XCTAssertEqual(fixture.output.scams.count, 1)
        XCTAssertEqual(fixture.output.scams.last.flatMap { $0 }?.address, "second")
    }

    func testChangingAssetInvalidatesPendingScamLookup() async {
        let fixture = SendInteractorFixture()
        await requestScam("recipient", fixture: fixture)
        let asset = makeAsset("b")
        await fixture.start(asset, test: self)
        let unwanted = expectation(description: "Previous chain scam result is ignored")
        unwanted.isInverted = true
        fixture.output.onScam = { unwanted.fulfill() }
        fixture.scam.finish("recipient", value: scam("recipient"))
        await fulfillment(of: [unwanted], timeout: 0.15)
        XCTAssertTrue(fixture.output.scams.isEmpty)
        fixture.provider.finish(
            asset,
            dependencies: fixture.dependencies(asset, service: SendTransferProbe())
        )
        await drainMain()
    }

    func testMissingAssetHasNoFeePaymentAsset() {
        XCTAssertNil(SendInteractorFixture().interactor.getFeePaymentChainAsset(for: nil))
    }

    func testAssetWithoutASeparateUtilityTokenPaysItsOwnFee() {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        XCTAssertEqual(fixture.interactor.getFeePaymentChainAsset(for: asset), asset)
    }

    private func makeAsset(_ chain: String) -> ChainAsset {
        SendPresenterFixture.chainAsset(chainId: chain, symbol: "AAA", precision: 2)
    }

    private func scam(_ address: String) -> ScamInfo {
        ScamInfo(name: "Warning", address: address, type: .scam, subtype: "test")
    }

    private func requestScam(_ address: String, fixture: SendInteractorFixture) async {
        let requested = expectation(description: "Scam lookup starts")
        fixture.scam.onRequest = { _ in requested.fulfill() }
        fixture.interactor.fetchScamInfo(for: address, chain: makeAsset("a").chain)
        await fulfillment(of: [requested], timeout: 1)
        fixture.scam.onRequest = nil
    }

    private func finishScam(_ address: String, value: ScamInfo?, fixture: SendInteractorFixture) async {
        let received = expectation(description: "Current scam result arrives")
        fixture.output.onScam = { received.fulfill() }
        fixture.scam.finish(address, value: value)
        await fulfillment(of: [received], timeout: 1)
        fixture.output.onScam = nil
    }

    private func drainMain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

extension SendInteractorOwnershipTests {
    func testOldSubscriptionHandlerIsIgnoredAfterSameAssetRefresh() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        let previous = try XCTUnwrap(fixture.adapter.latestHandler)
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        fixture.output.balances.removeAll()
        previous.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: try XCTUnwrap(fixture.wallet.substrateAccountId), chainAsset: asset
        )
        await drainMain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testQueuedSubscriptionBalanceIsIgnoredWhenContextRefreshStarts() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        let previous = try XCTUnwrap(fixture.adapter.latestHandler)
        fixture.output.balances.removeAll()
        previous.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: try XCTUnwrap(fixture.wallet.substrateAccountId), chainAsset: asset
        )
        await fixture.start(asset, test: self)
        fixture.provider.finish(
            asset,
            dependencies: fixture.dependencies(asset, service: SendTransferProbe())
        )
        // The old queued balance must not precede completion of the replacement fetch.
        XCTAssertTrue(fixture.output.balances.isEmpty)
        await drainMain()
    }

    func testCurrentSubscriptionRejectsAResultForAnotherAccount() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        fixture.output.balances.removeAll()
        let handler = try XCTUnwrap(fixture.adapter.latestHandler)
        handler.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: Data(repeating: 255, count: 32), chainAsset: asset
        )
        await drainMain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testCurrentSubscriptionHandlerSurvivesAWeakAdapterReference() async throws {
        let fixture = SendInteractorFixture()
        let asset = makeAsset("a")
        fixture.adapter.retainHandlers = false
        await fixture.load(asset, service: SendTransferProbe(), test: self)
        await drainMain()
        fixture.output.balances.removeAll()
        let handler = try XCTUnwrap(fixture.adapter.latestHandler)
        handler.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: try XCTUnwrap(fixture.wallet.substrateAccountId), chainAsset: asset
        )
        await drainMain()
        XCTAssertEqual(fixture.output.balances, [asset])
    }
}
