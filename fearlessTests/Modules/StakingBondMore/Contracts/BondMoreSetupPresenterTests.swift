import Foundation
import XCTest
@testable import fearless

@MainActor
final class BondMoreSetupPresenterTests: XCTestCase {
    func testSetupConnectsRealStateAndRendersInputHintAndMissingFee() throws {
        let f = try BondMoreSetupPresentationFixture()
        XCTAssertTrue(f.state.stateListener === f.presenter)
        XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.view.inputs.count, 1)
        XCTAssertEqual(f.view.hints, [R.string.localizable.stakingHintRewardBondMore(preferredLanguages: ["en"])])
        XCTAssertEqual(f.view.fees.count, 1); XCTAssertNil(f.view.fees[0])
        XCTAssertEqual(f.input.fees.map(\.identity), ["poolBondMore"])
        let b = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.fees.first?.closure)(b)
        XCTAssertEqual(b.calls, ["poolBondMore"])
    }

    func testReadyContinueRoutesExactAmountWalletAssetAndOriginalView() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready(); f.presenter.handleContinueAction()
        let route = try XCTUnwrap(f.router.confirmations.first)
        XCTAssertEqual(f.router.confirmations.count, 1); XCTAssertTrue(route.view === f.view)
        XCTAssertEqual(route.asset.chain.chainId, f.data.data.asset.chain.chainId)
        XCTAssertEqual(route.wallet.metaId, f.data.data.wallet.metaId)
        guard case let .pool(amount) = route.flow else { return XCTFail("Pool review route lost") }
        XCTAssertEqual(amount, Decimal(1234) / 100)
    }

    func testUnsetAmountCannotOpenConfirmation() throws {
        let f = try BondMoreSetupPresentationFixture(); f.presenter.handleContinueAction()
        XCTAssertTrue(f.router.confirmations.isEmpty)
    }

    func testMissingFeeBlocksNavigationAndRequestsFreshEstimate() throws {
        let f = try BondMoreSetupPresentationFixture(); f.presenter.updateAmount(12)
        let previous = f.input.fees.count; f.presenter.handleContinueAction()
        XCTAssertTrue(f.router.confirmations.isEmpty); XCTAssertEqual(f.input.fees.count, previous + 1)
    }

    func testAmountAboveSpendableBalanceCannotOpenConfirmation() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready(); f.presenter.updateAmount(100)
        f.presenter.handleContinueAction(); XCTAssertTrue(f.router.confirmations.isEmpty)
    }

    func testRemovedAccountCannotUsePreviouslyAvailableFunds() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready()
        f.state.didReceiveAccountInfo(result: .success(nil)); f.presenter.handleContinueAction()
        XCTAssertTrue(f.router.confirmations.isEmpty)
    }

    func testPercentageRoutesThroughRealStateAndUpdatesInput() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready(); f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, Decimal(9675) / 100)
        XCTAssertEqual(f.view.inputs.last?.decimalAmount, Decimal(9675) / 100)
    }

    func testFailedFeeRefreshClearsThePreviouslyRenderedQuote() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready()
        XCTAssertNotNil(try XCTUnwrap(f.view.fees.last))
        f.state.didReceiveFee(result: .failure(f.data.data.error))
        XCTAssertNil(try XCTUnwrap(f.view.fees.last))
    }

    func testPoolSetupCallbackRendersTheActualSelectedAccount() throws {
        let f = try BondMoreSetupPresentationFixture(); f.state.didSetup()
        XCTAssertEqual(f.view.accounts.map(\.name), [f.data.data.wallet.name])
        XCTAssertTrue(f.view.collators.isEmpty)
    }

    func testDetachedViewCannotOpenAnInvisibleConfirmation() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready(); f.presenter.view = nil
        f.presenter.handleContinueAction(); XCTAssertTrue(f.router.confirmations.isEmpty)
    }

    func testBackClosesNavigationBeforeADeferredContinue() throws {
        let f = try BondMoreSetupPresentationFixture(); f.ready()
        f.presenter.didTapBackButton(); f.presenter.handleContinueAction()
        XCTAssertEqual(f.router.dismissals, 1); XCTAssertTrue(f.router.confirmations.isEmpty)
    }

    func testQueuedAssetCannotRenderThroughAReplacementView() async throws {
        let f = try BondMoreSetupPresentationFixture(); await f.flush()
        let replacement = BondMoreSetupPresentationView()
        f.presenter.provideAsset(); f.presenter.view = replacement; await f.flush()
        XCTAssertTrue(replacement.assets.isEmpty)
        f.presenter.provideAsset(); await f.flush(); XCTAssertEqual(replacement.assets.count, 1)
    }

    func testQueuedAssetCannotRenderAfterBack() async throws {
        let f = try BondMoreSetupPresentationFixture(); await f.flush()
        let before = f.view.assets.count
        f.presenter.provideAsset(); f.presenter.didTapBackButton(); await f.flush()
        XCTAssertEqual(f.view.assets.count, before)
    }

    func testPresenterReleaseBreaksItsStateListenerCycle() async throws {
        var f: BondMoreSetupPresentationFixture? = try BondMoreSetupPresentationFixture()
        await f?.flush(); weak var presenter = f?.presenter
        f = nil; XCTAssertNil(presenter)
    }
}
