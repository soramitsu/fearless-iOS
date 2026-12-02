import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PayoutConfirmationPresenterTests: XCTestCase {
    func testSetupConnectsActualPoolStateAndEstimatesOneQuote() throws {
        let f = try PayoutConfirmationPresentationFixture()
        XCTAssertTrue(f.state.stateListener === f.presenter)
        XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.input.fees.count, 1)
        XCTAssertEqual(f.view.fees.count, 1); XCTAssertNil(f.view.fees[0]); XCTAssertTrue(f.input.submissions.isEmpty)
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.fees[0])(builder)
        XCTAssertEqual(builder.calls, ["claimPoolRewards"])
    }

    func testAccountAndRewardCallbacksRenderActualSingleClaimReview() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        let model = try XCTUnwrap(f.view.single.last.flatMap { $0 })
        XCTAssertEqual(model.senderAddress, f.data.data.validation.account().toAddress())
        XCTAssertTrue(model.amountString.value(for: Locale(identifier: "en_US")).contains("10"))
        XCTAssertEqual(f.view.rows.count, 1); XCTAssertTrue(f.view.rows[0].isEmpty)
    }

    func testMissingFeeBlocksSubmissionAndRequestsFreshEstimate() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.presenter.proceed()
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(f.input.fees.count, 2)
        XCTAssertEqual(f.view.starts, 0)
    }

    func testInsufficientSpendableBalanceBlocksClaim() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        f.state.didReceiveAccountInfo(result: .success(f.data.data.account(free: 124)))
        f.presenter.proceed(); XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testReadyRelayReviewSubmitsTheAuthorizedBatchAndCompletesOnce() async throws {
        let data = PayoutConfirmationFixture()
        let state = data.relay()
        let backend = try RelayPayoutFixture(wallet: data.data.wallet, chainAsset: data.data.asset, strategyOutput: state)
        backend.queue.maxConcurrentOperationCount = 1
        defer { backend.queue.cancelAllOperations() }
        let authorizer = CovHSendConfirmAuthorizer()
        let view = PayoutConfirmationPresentationView()
        let router = PayoutConfirmationPresentationRouter()
        let presenter = StakingPayoutConfirmationPresenter(
            balanceViewModelFactory: data.balanceFactory, payoutConfirmViewModelFactory: data.relayFactory(),
            dataValidatingFactory: data.data.validation.factory, chainAsset: data.data.asset,
            viewModelState: state, wallet: data.data.wallet, submissionAuthorizer: authorizer
        )
        presenter.interactor = StakingPayoutConfirmationInteractor(strategy: backend.strategy)
        presenter.wireframe = router
        presenter.view = view
        presenter.setup()
        backend.strategy.handleAccountInfo(
            result: .success(data.data.account()), accountId: try data.data.accountId(), chainAsset: data.data.asset
        )
        let quoted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in state.fee != nil }, object: nil)
        await fulfillment(of: [quoted], timeout: 5)

        authorizer.granted = false
        presenter.proceed()
        XCTAssertTrue(backend.extrinsic.closures.isEmpty)
        authorizer.granted = true
        presenter.proceed()
        presenter.proceed()
        XCTAssertEqual(authorizer.requests, 2)
        XCTAssertEqual(backend.extrinsic.closures.count, 1)
        XCTAssertTrue(try XCTUnwrap(backend.extrinsic.signers.first) as AnyObject === backend.signer)
        XCTAssertEqual(view.starts, 1)
        let builder = RelayPayoutBuilder()
        _ = try XCTUnwrap(backend.extrinsic.closures.first)(builder)
        XCTAssertEqual(builder.calls.map(\.era), RelayPayoutFixture.payouts.map(\.era))
        let complete = try XCTUnwrap(backend.extrinsic.completions.first)
        complete(.success("0xrelay"))
        complete(.success("0xrelay"))
        XCTAssertEqual(router.completed.count, 1)
        XCTAssertTrue(try XCTUnwrap(router.completed.first ?? nil) === view)
    }

    func testReadyClaimUsesExactPoolBuilderAndLoadingCallback() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        XCTAssertEqual(f.input.submissions.count, 1)
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.submissions[0])(builder)
        XCTAssertEqual(builder.calls, ["claimPoolRewards"])
        f.state.didStartPayout(); XCTAssertEqual(f.view.starts, 1)
    }

    func testDeniedAuthorizationLeavesClaimAvailableForExplicitRetry() throws {
        let fixture = try PayoutConfirmationPresentationFixture()
        fixture.ready()
        fixture.authorizer.granted = false
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.input.submissions.isEmpty)
        fixture.authorizer.granted = true
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.input.submissions.count, 1)
    }

    func testRepeatedProceedCannotSubmitTwiceBeforeStartCallback() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        f.presenter.proceed(); f.presenter.proceed()
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testRepeatedStartCallbackCannotRestartLoading() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.state.didStartPayout(); f.state.didStartPayout()
        XCTAssertEqual(f.view.starts, 1)
    }

    func testPoolSuccessCompletesExactMountedViewAndStopsLoading() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed(); f.state.didStartPayout()
        f.state.didCompletePayout(result: .success("pool-hash"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.completed.count, 1)
        XCTAssertTrue(f.router.completed[0] === f.view); XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testBatchSuccessCompletesReviewOnceForAllHashes() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed(); f.presenter.didStartPayout()
        f.presenter.didCompletePayout(txHashes: ["first-batch", "second-batch"])
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.completed.count, 1)
        XCTAssertTrue(f.router.completed[0] === f.view)
    }

    func testDuplicateCompletionDoesNotNavigateTwice() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.state.didCompletePayout(result: .success("pool-hash"))
        f.state.didCompletePayout(result: .success("pool-hash"))
        XCTAssertEqual(f.router.completed.count, 1); XCTAssertEqual(f.view.stops, 1)
    }

    func testCompletedReviewCannotSubmitAgain() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.state.didCompletePayout(result: .success("pool-hash")); f.presenter.proceed()
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testOriginalFailureIsPresentedAndExplicitRetryIsAllowed() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed(); f.state.didStartPayout()
        f.state.didFailPayout(error: f.data.data.error)
        XCTAssertEqual(f.view.stops, 1); XCTAssertTrue((f.router.errors.first as NSError?) === f.data.data.error)
        XCTAssertTrue(f.router.completed.isEmpty)
        f.presenter.proceed(); XCTAssertEqual(f.input.submissions.count, 2)
    }

    func testPoolResultFailureRetainsOriginalErrorAndView() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.state.didCompletePayout(result: .failure(f.data.data.error))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertTrue((f.router.errors[0] as NSError) === f.data.data.error)
        XCTAssertTrue(f.router.errorViews[0]?.controller === f.view)
    }

    func testUnhandledErrorFallsBackWithoutLosingOriginalFailure() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed(); f.router.handlesError = false
        f.state.didFailPayout(error: f.data.data.error)
        XCTAssertEqual(f.router.errors.count, 2); XCTAssertTrue((f.router.errors[0] as NSError) === f.data.data.error)
        XCTAssertTrue(f.router.errors[1] is CommonError)
    }

    func testUnsolicitedCallbacksDoNotLoadOrNavigate() throws {
        let f = try PayoutConfirmationPresentationFixture()
        f.presenter.didStartPayout(); f.presenter.didCompletePayout(txHashes: ["unsolicited"])
        f.presenter.didCompletePayout(result: .failure(f.data.data.error))
        XCTAssertEqual(f.view.starts, 0); XCTAssertEqual(f.view.stops, 0)
        XCTAssertTrue(f.router.completed.isEmpty); XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testDetachedViewCannotStartInvisibleClaim() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.view = nil
        f.presenter.proceed(); XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testPendingCompletionCannotNavigateThroughReplacementView() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        let replacement = PayoutConfirmationPresentationView(); f.presenter.view = replacement
        f.state.didCompletePayout(result: .success("original-review-hash"))
        XCTAssertEqual(replacement.stops, 0); XCTAssertTrue(f.router.completed.isEmpty)
    }

    func testBackClosesReviewBeforeLateCompletion() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.presenter.didTapBackButton(); f.state.didCompletePayout(result: .success("late-hash")); f.presenter.proceed()
        XCTAssertEqual(f.router.dismissals, 1); XCTAssertTrue(f.router.completed.isEmpty)
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testFailedQuoteRefreshClearsVisibleFee() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        XCTAssertTrue(try XCTUnwrap(f.view.fees.last.flatMap { $0 }).amount.contains("1.25"))
        f.state.didReceiveFee(result: .failure(f.data.data.error))
        XCTAssertNil(f.view.fees.last.flatMap { $0 })
    }

    func testPresenterReleaseBreaksItsStateListenerCycle() throws {
        var f: PayoutConfirmationPresentationFixture? = try PayoutConfirmationPresentationFixture()
        let state = f?.state; weak var presenter = f?.presenter
        f = nil; XCTAssertNil(presenter); XCTAssertNil(state?.stateListener)
    }

    func testAccountOptionsKeepExactReviewedAddress() throws {
        let explorer = ChainModel.ExternalApiExplorer(type: .subscan, types: [.address], url: "https://synthetic.invalid/{type}/{value}")
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: "reviewed-payout-chain", paraId: nil,
            name: "Reviewed chain", xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: .init(explorers: [explorer]), iosMinAppVersion: nil, identityChain: nil
        )
        let f = try PayoutConfirmationPresentationFixture(presentationChain: chain)
        defer { f.view.presentedControllers.removeAll() }
        let account = AccountInfoViewModel(title: "Recipient", address: "reviewed-reward-address", name: "Rewards", icon: nil)
        f.presenter.presentAccountOptions(for: account)
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(f.view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), account.address)
        XCTAssertEqual(alert.actions.map(\.title), [
            R.string.localizable.commonCopyAddress(preferredLanguages: ["en"]),
            explorer.type.actionTitle().value(for: Locale(identifier: "en")),
            R.string.localizable.commonCancel(preferredLanguages: ["en"])
        ])
        XCTAssertEqual(alert.actions.last?.style, .cancel)
        f.presenter.view = nil; f.presenter.presentAccountOptions(for: account)
        XCTAssertEqual(f.view.presentedControllers.count, 1)
    }

    func testHeldRewardWarningAcceptsOnlyOneSubmissionForTheCurrentReview() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        defer { f.data.data.validation.presenter.actions.removeAll() }
        f.state.didRecieve(account: f.data.data.validation.account(), rewardAmount: 1)
        f.presenter.proceed()
        XCTAssertTrue(f.input.submissions.isEmpty)
        XCTAssertEqual(f.data.data.validation.presenter.actions.count, 1)
        let accept = try XCTUnwrap(f.data.data.validation.presenter.actions.first?.handler)
        accept(); accept()
        XCTAssertEqual(f.input.submissions.count, 1)
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.submissions[0])(builder)
        XCTAssertEqual(builder.calls, ["claimPoolRewards"])
    }

    func testHeldRewardWarningCannotSubmitAfterBack() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        defer { f.data.data.validation.presenter.actions.removeAll() }
        f.state.didRecieve(account: f.data.data.validation.account(), rewardAmount: 1)
        f.presenter.proceed()
        XCTAssertTrue(f.input.submissions.isEmpty)
        let accept = try XCTUnwrap(f.data.data.validation.presenter.actions.first?.handler)
        f.presenter.didTapBackButton(); accept()
        XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(f.view.starts, 0)
    }

    func testHeldRewardWarningCannotSubmitThroughReplacementView() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        defer { f.data.data.validation.presenter.actions.removeAll() }
        f.state.didRecieve(account: f.data.data.validation.account(), rewardAmount: 1)
        f.presenter.proceed()
        XCTAssertTrue(f.input.submissions.isEmpty)
        let accept = try XCTUnwrap(f.data.data.validation.presenter.actions.first?.handler)
        let replacement = PayoutConfirmationPresentationView(); f.presenter.view = replacement
        accept()
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(replacement.starts, 0)
        XCTAssertTrue(f.router.completed.isEmpty)
    }

    func testCompletionDoesNotNavigateAfterLoadingCallbackReplacesOwner() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        let replacement = PayoutConfirmationPresentationView()
        f.view.onStopLoading = { [weak presenter = f.presenter] in presenter?.view = replacement }
        defer { f.view.onStopLoading = nil }
        f.state.didCompletePayout(result: .success("original-hash"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(replacement.stops, 0)
        XCTAssertTrue(f.router.completed.isEmpty)
    }

    func testCompletionDoesNotNavigateAfterLoadingCallbackClosesReview() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready(); f.presenter.proceed()
        f.view.onStopLoading = { [weak presenter = f.presenter] in presenter?.didTapBackButton() }
        defer { f.view.onStopLoading = nil }
        f.state.didCompletePayout(result: .success("closed-hash"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.router.completed.isEmpty)
        f.presenter.proceed(); XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testOlderWarningCannotAuthorizeAReplacementProceedAttempt() throws {
        let f = try PayoutConfirmationPresentationFixture(); f.ready()
        defer { f.data.data.validation.presenter.actions.removeAll() }
        f.state.didRecieve(account: f.data.data.validation.account(), rewardAmount: 1)
        f.presenter.proceed()
        let previous = try XCTUnwrap(f.data.data.validation.presenter.actions.first?.handler)
        f.presenter.proceed()
        XCTAssertEqual(f.data.data.validation.presenter.messages.count, 2)
        XCTAssertEqual(f.data.data.validation.presenter.actions.count, 1)
        let current = try XCTUnwrap(f.data.data.validation.presenter.actions.last?.handler)
        previous(); XCTAssertTrue(f.input.submissions.isEmpty)
        current(); XCTAssertEqual(f.input.submissions.count, 1)
        f.state.didCompletePayout(result: .success("current-review"))
        XCTAssertEqual(f.router.completed.count, 1); XCTAssertTrue(f.router.completed[0] === f.view)
    }
}
