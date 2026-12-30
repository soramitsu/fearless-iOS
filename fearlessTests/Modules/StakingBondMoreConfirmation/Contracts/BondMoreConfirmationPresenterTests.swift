import BigInt
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BondMoreConfirmationPresenterTests: XCTestCase {
    func testSetupRendersTheActualReviewAndEstimatesTheMatchingCall() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); await f.flush()
        XCTAssertTrue(f.state.stateListener === f.presenter)
        XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.input.fees.count, 1)
        XCTAssertEqual(f.input.fees[0].identity, "poolBondMore")
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.fees[0].closure)(builder)
        XCTAssertEqual(builder.calls, ["poolBondMore"])
        XCTAssertEqual(f.view.confirmations.count, 1); XCTAssertEqual(f.view.assets.count, 1)
        XCTAssertNil(f.view.fees[0]); XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testMissingFeeBlocksSubmissionAndRequestsFreshEstimate() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); await f.flush(); f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(f.input.fees.count, 2); XCTAssertEqual(f.view.starts, 0)
    }

    func testAmountPlusFeeCannotExceedActualSpendableBalance() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush()
        f.state.didReceiveAccountInfo(result: .success(f.data.data.account(free: 1358)))
        f.presenter.confirm(); XCTAssertTrue(f.input.submissions.isEmpty)
        f.state.didReceiveAccountInfo(result: .success(f.data.data.account(free: 1359)))
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 1)
        await f.flush()
    }

    func testReadyConfirmationSubmitsTheExactReviewedPoolAmount() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.data.calls.amounts = []
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.view.starts, 1)
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.submissions[0])(builder)
        XCTAssertEqual(builder.calls, ["poolBondMore"])
        XCTAssertEqual(try XCTUnwrap(builder.arguments.first as? BigUInt), 1234)
    }

    func testDeniedAuthorizationAllowsAnExplicitRetry() async throws {
        let fixture = try BondMoreConfirmationPresentationFixture()
        fixture.ready()
        await fixture.flush()
        fixture.authorizer.granted = false
        fixture.presenter.confirm()
        XCTAssertTrue(fixture.input.submissions.isEmpty)
        XCTAssertEqual(fixture.view.starts, 0)
        fixture.authorizer.granted = true
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.authorizer.requests, 2)
        XCTAssertEqual(fixture.input.submissions.count, 1)
    }

    func testRepeatedConfirmCannotSubmitTwiceWhilePending() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush()
        f.presenter.confirm(); f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.view.starts, 1)
    }

    func testSuccessRoutesTheOriginalViewAssetAndExactHash() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        f.state.didSubmitBonding(result: .success("reviewed-bond-more-hash"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.completions.count, 1)
        let completion = try XCTUnwrap(f.router.completions.first)
        XCTAssertTrue(completion.view === f.view); XCTAssertEqual(completion.asset.chain.chainId, f.data.data.asset.chain.chainId)
        XCTAssertEqual(completion.asset.asset.id, f.data.data.asset.asset.id); XCTAssertEqual(completion.hash, "reviewed-bond-more-hash")
    }

    func testCompletedReviewCannotSubmitAgain() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        f.state.didSubmitBonding(result: .success("accepted-hash")); f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.router.completions.count, 1)
    }

    func testDuplicateCompletionCannotNavigateTheSameReviewTwice() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        f.state.didSubmitBonding(result: .success("first")); f.state.didSubmitBonding(result: .success("duplicate"))
        XCTAssertEqual(f.router.completions.map(\.hash), ["first"]); XCTAssertEqual(f.view.stops, 1)
    }

    func testUnsolicitedCompletionCannotStopOrNavigateAReview() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); await f.flush()
        f.state.didSubmitBonding(result: .success("unsolicited"))
        XCTAssertTrue(f.router.completions.isEmpty); XCTAssertEqual(f.view.stops, 0)
    }

    func testFailureShowsOriginalReviewAndAllowsAnExplicitRetry() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        f.state.didSubmitBonding(result: .failure(f.data.data.error))
        XCTAssertEqual(f.router.failures.count, 1); XCTAssertTrue(f.router.failures.first === f.view)
        XCTAssertEqual(f.view.stops, 1); XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 2)
    }

    func testDetachedViewCannotStartAnInvisibleSubmission() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.view = nil
        f.presenter.confirm(); XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testPendingCompletionCannotUseAReplacementView() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        let replacement = BondMoreConfirmationPresentationView(); f.presenter.view = replacement
        f.state.didSubmitBonding(result: .success("old-review"))
        XCTAssertTrue(f.router.completions.isEmpty); XCTAssertEqual(replacement.stops, 0)
    }

    func testBackClosesTheReviewBeforeLateCompletionOrAnotherConfirm() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush(); f.presenter.confirm()
        f.presenter.didTapBackButton(); f.state.didSubmitBonding(result: .success("late")); f.presenter.confirm()
        XCTAssertEqual(f.router.dismissals, 1); XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testFailedFeeRefreshRemovesPreviouslyVisibleQuote() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush()
        XCTAssertTrue(try XCTUnwrap(f.view.fees.last.flatMap { $0 }).amount.contains("1.25"))
        f.state.didReceiveFee(result: .failure(f.data.data.error))
        XCTAssertNil(f.view.fees.last.flatMap { $0 })
    }

    func testPresenterReleaseBreaksItsStateListenerCycle() async throws {
        var f: BondMoreConfirmationPresentationFixture? = try BondMoreConfirmationPresentationFixture()
        await f?.flush()
        let state = f?.state; weak var presenter = f?.presenter
        f = nil; XCTAssertNil(presenter); XCTAssertNil(state?.stateListener)
    }

    func testQueuedConfirmationCannotRenderThroughReplacementView() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); await f.flush(); f.view.confirmations = []
        f.presenter.provideConfirmationViewModel()
        let replacement = BondMoreConfirmationPresentationView(); f.presenter.view = replacement
        await f.flush()
        XCTAssertTrue(replacement.confirmations.isEmpty); XCTAssertTrue(f.view.confirmations.isEmpty)
    }

    func testQueuedConfirmationCannotRenderAfterBack() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); await f.flush(); f.view.confirmations = []
        f.presenter.provideConfirmationViewModel(); f.presenter.didTapBackButton(); await f.flush()
        XCTAssertEqual(f.router.dismissals, 1); XCTAssertTrue(f.view.confirmations.isEmpty)
    }

    func testExistingQuoteAvoidsAnUnnecessaryEstimate() async throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); await f.flush()
        f.presenter.refreshFeeIfNeeded(); XCTAssertEqual(f.input.fees.count, 1)
    }

    func testAccountOptionsUseTheReviewedAddressAndExactChainExplorer() async throws {
        let explorer = ChainModel.ExternalApiExplorer(type: .subscan, types: [.address], url: "https://synthetic.invalid/{type}/{value}")
        let chain = ChainModel(rank: nil, disabled: false, chainId: "reviewed-bond-more-chain", paraId: nil, name: "Reviewed chain", xcm: nil, nodes: [], addressPrefix: 42, icon: nil, externalApi: .init(explorers: [explorer]), iosMinAppVersion: nil, identityChain: nil)
        let f = try BondMoreConfirmationPresentationFixture(presentationChain: chain); await f.flush()
        defer { f.view.presentedControllers.removeAll() }
        f.presenter.selectAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(f.view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), f.state.accountAddress)
        XCTAssertEqual(alert.actions.map(\.title), [R.string.localizable.commonCopyAddress(preferredLanguages: ["en"]), explorer.type.actionTitle().value(for: Locale(identifier: "en")), R.string.localizable.commonCancel(preferredLanguages: ["en"])])
        XCTAssertEqual(alert.actions.last?.style, .cancel)
        f.presenter.view = nil; f.presenter.selectAccount(); XCTAssertEqual(f.view.presentedControllers.count, 1)
    }

    func testLoadingStartCannotSubmitAfterItsCallbackReplacesTheOwner() throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready()
        let replacement = BondMoreConfirmationPresentationView()
        f.view.onStartLoading = { [weak presenter = f.presenter] in presenter?.view = replacement }
        defer { f.view.onStartLoading = nil }
        f.presenter.confirm()
        XCTAssertEqual(f.view.starts, 1); XCTAssertEqual(replacement.starts, 0)
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.confirm()
        XCTAssertEqual(replacement.starts, 1); XCTAssertEqual(f.input.submissions.count, 1)
        f.presenter.didSubmitBonding(result: .success("replacement-review"))
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertTrue(f.router.completions.first?.view === replacement)
    }

    func testLoadingStopCannotNavigateAfterItsCallbackClosesTheReview() throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        f.view.onStopLoading = { [weak presenter = f.presenter] in presenter?.didTapBackButton() }
        defer { f.view.onStopLoading = nil }
        f.presenter.didSubmitBonding(result: .success("closed-review"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testLoadingStopCannotNavigateThroughItsReplacementOwner() throws {
        let f = try BondMoreConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        let replacement = BondMoreConfirmationPresentationView()
        f.view.onStopLoading = { [weak presenter = f.presenter] in presenter?.view = replacement }
        defer { f.view.onStopLoading = nil }
        f.presenter.didSubmitBonding(result: .success("old-owner"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(replacement.stops, 0)
        XCTAssertTrue(f.router.completions.isEmpty)
    }
}
