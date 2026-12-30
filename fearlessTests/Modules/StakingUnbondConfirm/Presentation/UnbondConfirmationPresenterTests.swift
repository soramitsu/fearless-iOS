import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationPresenterTests: XCTestCase {
    func testDeniedPINAllowsAnExplicitRetryWithoutSubmitting() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.authorizer.granted = false
        f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty)
        f.authorizer.granted = true
        f.presenter.confirm()
        XCTAssertEqual(f.authorizer.requests, 2)
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testSetupBindsActualStateAndRequestsFeeWithoutSubmitting() throws {
        let f = try UnbondConfirmationPresentationFixture()
        XCTAssertTrue(f.state.stateListener === f.presenter)
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertEqual(f.input.fees.count, 1)
        XCTAssertEqual(f.input.fees.first?.identity, "poolUnbond")
        XCTAssertEqual(f.view.confirmations.count, 1)
        XCTAssertEqual(f.view.assets.first?.symbol, "TST")
        XCTAssertEqual(f.view.fees.count, 1)
        XCTAssertNil(f.view.fees[0])
        XCTAssertTrue(f.view.durations.isEmpty)
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testMissingFeeBlocksSubmitAndRequestsAnotherEstimate() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty)
        XCTAssertEqual(f.view.starts, 0)
        XCTAssertEqual(f.input.fees.count, 2)
    }

    func testInsufficientFeePayingBalanceBlocksSubmit() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        f.state.didReceiveAccountInfo(result: .success(f.data.data.account(free: 124)))
        f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty)
        XCTAssertEqual(f.view.starts, 0)
    }

    func testReadyConfirmationSubmitsExactReviewedAccountAndAmount() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.data.calls.clear()
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.view.starts, 1)
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(f.input.submissions[0])(builder)
        XCTAssertEqual(builder.calls, ["poolUnbond"])
        let reviewedCall = try XCTUnwrap(builder.arguments.first as? PoolUnbondCall)
        XCTAssertEqual(reviewedCall.memberAccount, try .accoundId(f.data.data.accountId()))
        XCTAssertEqual(reviewedCall.unbondingPoints, 1234)
        XCTAssertEqual(f.state.inputAmount, Decimal(1234) / 100)
        XCTAssertEqual(f.state.accountAddress, f.data.data.wallet.fetch(for: f.data.data.asset.chain.accountRequest())?.toAddress())
    }

    func testRepeatedConfirmWhileSubmissionPendingSubmitsOnlyOnce() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.view.starts, 1)
    }

    func testSubmissionFailureStopsLoadingAndAllowsExplicitRetry() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        f.presenter.didSubmitUnbonding(result: .failure(f.data.data.error))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.failures, 1)
        XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 2)
        XCTAssertEqual(f.view.starts, 2)
    }

    func testSuccessStopsLoadingAndPreservesExactTransactionAndAsset() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        f.presenter.didSubmitUnbonding(result: .success("synthetic-unbond-hash"))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.count, 1)
        let completion = try XCTUnwrap(f.router.completions.first)
        XCTAssertEqual(completion.hash, "synthetic-unbond-hash")
        XCTAssertEqual(completion.chain, f.data.data.asset.chain.chainId)
        XCTAssertEqual(completion.asset, f.data.data.asset.asset.id)
        XCTAssertEqual(f.router.failures, 0)
    }

    func testDuplicateSuccessCannotCompleteTheSameReviewTwice() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        f.presenter.didSubmitUnbonding(result: .success("synthetic-unbond-hash"))
        f.presenter.didSubmitUnbonding(result: .success("synthetic-unbond-hash"))
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertEqual(f.view.stops, 1)
    }

    func testCompletedReviewCannotSubmitTheSameUnbondAgain() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        f.presenter.didSubmitUnbonding(result: .success("synthetic-unbond-hash"))
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertEqual(f.router.completions.count, 1)
    }

    func testCompletionWithoutPendingSubmissionCannotNavigate() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.presenter.didSubmitUnbonding(result: .success("unsolicited-hash"))
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertEqual(f.view.stops, 0)
    }

    func testDetachedViewCannotStartAnInvisibleSubmission() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.view = nil
        f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testSelectingAccountUsesCurrentWalletAddressAndChain() throws {
        let explorer = ChainModel.ExternalApiExplorer(type: .subscan, types: [.address], url: "https://synthetic.invalid/{type}/{value}")
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "reviewed-unbond-chain",
            paraId: nil,
            name: "Reviewed chain",
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            externalApi: .init(explorers: [explorer]),
            iosMinAppVersion: nil,
            identityChain: nil
        )
        let f = try UnbondConfirmationPresentationFixture(presentationChain: chain)
        defer { f.view.presentedControllers.removeAll() }
        f.presenter.selectAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(f.view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), f.state.accountAddress)
        XCTAssertEqual(alert.actions.map(\.title), [
            R.string.localizable.commonCopyAddress(preferredLanguages: ["en"]),
            explorer.type.actionTitle().value(for: Locale(identifier: "en")),
            R.string.localizable.commonCancel(preferredLanguages: ["en"])
        ])
        XCTAssertEqual(alert.actions.last?.style, .cancel)
        f.presenter.view = nil
        f.presenter.selectAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
    }

    func testBackActionDismissesWithoutSubmitting() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.presenter.didTapBackButton()
        XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testFeeUpdatesAndFailureClearPresentedAmount() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        XCTAssertTrue(try XCTUnwrap(f.view.fees.last.flatMap { $0 }).amount.contains("1.25"))
        f.state.didReceiveFee(result: .failure(f.data.data.error))
        XCTAssertNil(f.view.fees.last.flatMap { $0 })
        XCTAssertEqual(f.input.fees.count, 2)
    }

    func testPoolFeeFallbackBuildsLegacyCallWithReviewedAmount() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.data.calls.clear()
        f.presenter.didReceiveFeeError()
        XCTAssertEqual(f.input.fees.count, 2)
        XCTAssertEqual(f.data.calls.amounts.first, 1234)
        XCTAssertEqual(f.data.calls.accounts.first, try f.data.data.accountId())
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(f.input.fees.last?.closure)(builder)
        XCTAssertEqual(builder.calls, ["poolUnbondOld"])
    }

    func testPresenterReleaseDoesNotLeaveAStateOwnershipCycle() throws {
        var f: UnbondConfirmationPresentationFixture? = try UnbondConfirmationPresentationFixture()
        weak var presenter = f?.presenter
        let retainedState = f?.state
        f = nil
        XCTAssertNil(presenter)
        XCTAssertNil(retainedState?.stateListener)
    }
}
