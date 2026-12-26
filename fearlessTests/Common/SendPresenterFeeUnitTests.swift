import BigInt
import SSFModels
import XCTest
@testable import fearless

final class SendPresenterFeeUnitTests: XCTestCase {
    func testTipDisplayUsesNativeAssetPrecision() throws {
        let fixture = try mixedAssetFixture()
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.didReceiveTip(result: .success(10000))
        flush()
        XCTAssertEqual(fixture.view.tipModel?.balanceViewModel?.amount, "1 NAT")
        XCTAssertEqual(fixture.interactor.estimates.last?.tip, 10000)
        XCTAssertEqual(fixture.view.tipStops, 1)
    }

    func testNativeTipDoesNotConsumeTransferredTokenUnits() throws {
        let fixture = try mixedAssetFixture()
        fixture.loadBalance(1000)
        let native = try XCTUnwrap(fixture.interactor.feeAsset)
        fixture.loadBalance(100_000, for: native)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveTip(result: .success(10000))
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 10000)))
        fixture.presenter.didTapContinueButton()
        let call = try XCTUnwrap(fixture.router.confirmations.first)
        XCTAssertEqual(call.amount, 100)
        guard case let .transfer(transfer) = call else { return XCTFail("Expected native fee transfer") }
        XCTAssertEqual(transfer.tip, 10000)
    }

    func testUnrelatedUtilityBalanceCannotAuthorizeOverspending() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        let other = SendPresenterFixture.chainAsset(chainId: "unrelated", symbol: "OTHER", precision: 2)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 9900)), for: other)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(15)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangingAmountWaitsForTheNewFeeBeforeConfirming() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.updateAmount(2)
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.first?.amount, 200)
    }

    func testAmountBelowOneAtomicUnitCannotConfirmAZeroTransfer() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(Decimal(string: "0.001") ?? 0)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testFailedTipRefreshClearsThePreviousDisplay() throws {
        let fixture = try mixedAssetFixture()
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.didReceiveTip(result: .success(10000))
        flush()
        XCTAssertNotNil(fixture.view.tipModel?.balanceViewModel)
        fixture.presenter.didReceiveTip(result: .failure(URLError(.timedOut)))
        flush()
        XCTAssertNil(fixture.view.tipModel?.balanceViewModel)
        XCTAssertNil(fixture.interactor.estimates.last?.tip)
    }

    func testScamCallbackForPreviousRecipientCannotRestoreItsBadge() throws {
        let fixture = try SendPresenterFixture()
        fixture.presenter.searchTextDidChanged("current")
        fixture.presenter.didReceive(scamInfo: ScamInfo(
            name: "Warning", address: "previous", type: .scam, subtype: "test"
        ))
        flush()
        XCTAssertNil(fixture.view.scam)
    }

    private func mixedAssetFixture() throws -> SendPresenterFixture {
        let token = SendPresenterFixture.chainAsset(
            chainId: "mixed",
            symbol: "TOKEN",
            precision: 2,
            assetId: "1",
            utility: false
        )
        let nativeAsset = SendPresenterFixture.chainAsset(chainId: "mixed", symbol: "NAT", precision: 4).asset
        token.chain.assets.insert(nativeAsset)
        let native = ChainAsset(chain: token.chain, asset: nativeAsset)
        return try SendPresenterFixture(asset: token, feeAsset: native)
    }

    private func flush() {
        let drained = expectation(description: "Queued presenter bindings")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
