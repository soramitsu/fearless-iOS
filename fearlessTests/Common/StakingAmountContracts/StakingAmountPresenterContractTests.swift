import BigInt
import SSFModels
import XCTest
@testable import fearless

final class StakingAmountPresenterContractTests: XCTestCase {
    enum Failure: Error { case offline }

    func testSetupStartsInteractorAndRealFeeConstruction() {
        let f = StakingAmountPresenterFixture()
        XCTAssertEqual(f.interactor.setups, 1)
        XCTAssertEqual(f.interactor.feeClosures.count, 1)
        XCTAssertTrue(f.view.loading)
    }

    func testSetupPresentsRealInitialAmount() {
        let f = StakingAmountPresenterFixture(amount: 17)
        XCTAssertEqual(f.view.inputs.last?.decimalAmount, 17)
        XCTAssertEqual(f.view.inputs.last?.symbol, "UNIT")
    }

    func testSetupPresentsUnknownAmountWithoutInventingInput() {
        let f = StakingAmountPresenterFixture(amount: nil)
        XCTAssertNil(f.view.inputs.last?.decimalAmount)
    }

    func testSetupPresentsInitialRestakeChoiceWithoutRewardEstimate() {
        let f = StakingAmountPresenterFixture()
        guard let reward = f.view.rewards.last else { return XCTFail("missing reward choice") }
        if case .restake = reward.type {} else {
            XCTFail("wrong initial destination")
        }
        XCTAssertNil(reward.rewardViewModel)
    }

    func testFeeRequestBuildsActualCurrentBondAmount() throws {
        let f = StakingAmountPresenterFixture(amount: 17)
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(f.interactor.feeClosures.first)(builder)
        XCTAssertEqual(f.data.calls.bonds.first?.amount, 1700)
    }

    func testAmountEditUpdatesRealStateAndRequestsNewFee() {
        let f = StakingAmountPresenterFixture()
        f.presenter.updateAmount(23)
        XCTAssertEqual(f.data.state.amount, 23)
        XCTAssertEqual(f.interactor.feeClosures.count, 2)
        XCTAssertEqual(f.view.assets.last?.symbol, "UNIT")
    }

    func testPercentageUsesSpendableBalanceAfterFeeAndDeposit() {
        let f = StakingAmountPresenterFixture(); f.ready()
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.data.state.amount, 97)
        XCTAssertEqual(f.view.inputs.last?.decimalAmount, 97)
        XCTAssertEqual(f.interactor.feeClosures.count, 2)
    }

    func testHalfPercentageProducesExactReviewAmount() {
        let f = StakingAmountPresenterFixture(); f.ready()
        f.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(f.data.state.amount, Decimal(string: "48.5"))
    }

    func testUnknownFeeDoesNotChooseAHiddenPercentage() {
        let f = StakingAmountPresenterFixture(); f.balance()
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.data.state.amount, 10)
        XCTAssertEqual(f.interactor.feeClosures.count, 1)
    }

    func testUnknownBalanceDoesNotChooseAHiddenPercentage() {
        let f = StakingAmountPresenterFixture(); f.data.balance()
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.data.state.amount, 10)
    }

    func testBalanceConsumedByFeeShowsAmountWarning() {
        let f = StakingAmountPresenterFixture(); f.ready(); f.balance(free: 100)
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.router.amountTooHigh, 1)
        XCTAssertEqual(f.data.state.amount, 10)
        XCTAssertEqual(f.interactor.feeClosures.count, 1)
    }

    func testFrozenFundsCannotEnterStakingPercentage() {
        let f = StakingAmountPresenterFixture(); f.ready(); f.balance(frozen: 4000)
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.data.state.amount, 57)
    }

    func testReservedFundsCannotEnterStakingPercentage() {
        let f = StakingAmountPresenterFixture(); f.ready(); f.balance(reserved: 20000)
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.data.state.amount, 97)
    }

    func testAbsentAccountBalanceIsDisplayedAsZeroAndCannotBeStaked() {
        let f = StakingAmountPresenterFixture(); f.ready()
        f.presenter.didReceive(balance: nil); f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.router.amountTooHigh, 1)
        XCTAssertEqual(f.data.state.amount, 10)
    }

    func testPayoutChoiceChangesReviewAndReestimatesFee() {
        let f = StakingAmountPresenterFixture()
        f.presenter.selectPayoutDestination()
        XCTAssertNotEqual(StakingAmountPresenterFixture.destination(f.data.state.rewardDestination), "restake")
        XCTAssertEqual(f.interactor.feeClosures.count, 2)
        XCTAssertFalse(f.view.models.isEmpty)
    }

    func testRestakeChoiceReplacesPayoutInReview() {
        let f = StakingAmountPresenterFixture(); f.presenter.selectPayoutDestination()
        f.presenter.selectRestakeDestination()
        XCTAssertEqual(StakingAmountPresenterFixture.destination(f.data.state.rewardDestination), "restake")
        XCTAssertEqual(f.interactor.feeClosures.count, 3)
    }

    func testRepeatedPayoutTapOwnsOnlyOnePendingAccountRequest() {
        let f = StakingAmountPresenterFixture()
        f.presenter.selectPayoutAccount(); f.presenter.selectPayoutAccount()
        XCTAssertEqual(f.interactor.accountRequests, 1)
    }

    func testCompletedAccountRequestAllowsAnotherSelection() throws {
        let f = StakingAmountPresenterFixture(); f.presenter.selectPayoutAccount()
        let account = try XCTUnwrap(f.data.state.payoutAccount)
        f.presenter.didReceive(accounts: [account]); f.presenter.selectPayoutAccount()
        XCTAssertEqual(f.interactor.accountRequests, 2)
        XCTAssertEqual(f.router.selections.count, 1)
        XCTAssertEqual(f.router.selections[0].1.accountId, account.accountId)
    }

    func testMissingPayoutAccountDoesNotLeaveRequestLocked() {
        let f = StakingAmountPresenterFixture(account: nil)
        f.presenter.selectPayoutAccount(); f.presenter.didReceive(accounts: [])
        f.presenter.selectPayoutAccount()
        XCTAssertEqual(f.interactor.accountRequests, 2)
        XCTAssertTrue(f.router.selections.isEmpty)
    }

    func testAccountErrorUnlocksTheNextAccountRequest() {
        let f = StakingAmountPresenterFixture(); f.presenter.selectPayoutAccount()
        f.presenter.didReceive(error: Failure.offline); f.presenter.selectPayoutAccount()
        XCTAssertEqual(f.interactor.accountRequests, 2)
    }

    func testFeeErrorStopsTheVisibleLoadingState() {
        let f = StakingAmountPresenterFixture()
        XCTAssertTrue(f.view.loading)
        f.presenter.didReceive(error: Failure.offline)
        XCTAssertFalse(f.view.loading)
        XCTAssertEqual(f.router.errors.count, 1)
    }

    func testHandledErrorDoesNotProduceDuplicateLog() {
        let f = StakingAmountPresenterFixture(); f.presenter.didReceive(error: Failure.offline)
        XCTAssertTrue(f.logger.errors.isEmpty)
    }

    func testUnhandledErrorIsLoggedWithItsContext() {
        let f = StakingAmountPresenterFixture(); f.router.handlesErrors = false
        f.presenter.didReceive(error: Failure.offline)
        XCTAssertEqual(f.logger.errors.count, 1)
        XCTAssertTrue(f.logger.errors[0].contains("offline"))
    }

    func testCalculatorErrorUsesSamePresentationBoundary() {
        let f = StakingAmountPresenterFixture(); f.presenter.didReceive(calculatorError: Failure.offline)
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertTrue(f.logger.errors.isEmpty)
    }

    func testUnhandledCalculatorErrorIsLogged() {
        let f = StakingAmountPresenterFixture(); f.router.handlesErrors = false
        f.presenter.didReceive(calculatorError: Failure.offline)
        XCTAssertEqual(f.logger.errors.count, 1)
    }

    func testRealCalculatorRefreshesRewardPresentation() {
        let f = StakingAmountPresenterFixture()
        let calculator = RewardCalculatorEngine(
            chainId: f.data.asset.chain.chainId,
            assetPrecision: 2,
            totalIssuance: 100_000,
            validators: [],
            eraDurationInSeconds: 3600
        )
        f.presenter.didReceive(calculator: calculator)
        XCTAssertEqual(f.view.rewards.count, 2)
        XCTAssertNotNil(f.view.rewards.last?.rewardViewModel)
    }

    func testPickerAppliesTheSelectedAccountFromItsOwnContext() throws {
        let f = StakingAmountPresenterFixture()
        let alternate = try XCTUnwrap(StakingAmountStateFixture(account: Data(repeating: 2, count: 32)).state.payoutAccount)
        f.presenter.didReceive(accounts: [alternate])
        f.router.selectionDelegate?.modalPickerDidSelectModelAtIndex(0, context: f.router.selections[0].2)
        XCTAssertEqual(f.data.state.payoutAccount?.accountId, alternate.accountId)
        XCTAssertEqual(StakingAmountPresenterFixture.destination(f.data.state.rewardDestination), alternate.accountId.base64EncodedString())
    }

    func testUnrelatedPickerContextDoesNotChangePayout() {
        let f = StakingAmountPresenterFixture(); let before = f.data.state.payoutAccount?.accountId
        f.presenter.modalPickerDidSelectModelAtIndex(0, context: NSObject())
        XCTAssertEqual(f.data.state.payoutAccount?.accountId, before)
    }

    func testValidContinueRoutesExactAmountAssetChainAndWallet() {
        let f = StakingAmountPresenterFixture(amount: 15); f.ready(); f.presenter.proceed()
        XCTAssertEqual(f.router.reviews.count, 1)
        guard let review = f.router.reviews.first else { return }
        XCTAssertEqual(review.0.amount, 15)
        XCTAssertEqual(review.1.id, f.data.asset.asset.id)
        XCTAssertEqual(review.2.chainId, f.data.asset.chain.chainId)
        XCTAssertEqual(review.3.metaId, f.data.wallet.metaId)
    }

    func testMissingFeeBlocksContinueAndAllowsFeeRetry() {
        let f = StakingAmountPresenterFixture(); f.balance(); f.presenter.proceed()
        XCTAssertTrue(f.router.reviews.isEmpty)
        XCTAssertFalse(f.data.messages.messages.isEmpty)
    }

    func testAmountBeyondBalanceCannotRouteReview() {
        let f = StakingAmountPresenterFixture(amount: 200); f.ready(); f.presenter.proceed()
        XCTAssertTrue(f.router.reviews.isEmpty)
    }

    func testAmountBelowNetworkMinimumCannotRouteReview() {
        let f = StakingAmountPresenterFixture(amount: 1); f.ready(); f.presenter.proceed()
        XCTAssertTrue(f.router.reviews.isEmpty)
    }

    func testStateFeeCompletionStopsLoadingAndPresentsReadiness() {
        let f = StakingAmountPresenterFixture(); f.ready()
        f.data.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 300))
        XCTAssertFalse(f.view.loading)
        XCTAssertEqual(f.data.state.fee, 3)
        XCTAssertEqual(f.view.models.last?.continueAvailable, true)
    }

    func testLearnMoreRoutesCurrentStateURL() {
        let f = StakingAmountPresenterFixture(); f.presenter.selectLearnMore()
        XCTAssertEqual(f.router.urls, [ApplicationConfig.shared.learnPayoutURL])
    }

    func testLearnMoreRequiresAPresentingView() {
        let f = StakingAmountPresenterFixture(); f.presenter.view = nil; f.presenter.selectLearnMore()
        XCTAssertTrue(f.router.urls.isEmpty)
    }

    func testCloseRoutesOnlyToTheOwnedWireframe() {
        let f = StakingAmountPresenterFixture(); f.presenter.close()
        XCTAssertEqual(f.router.closes, 1)
        XCTAssertTrue(f.router.reviews.isEmpty)
    }

    func testNegativePickerIndexDoesNotChangePayout() throws {
        let f = StakingAmountPresenterFixture()
        let account = try XCTUnwrap(f.data.state.payoutAccount)
        f.presenter.didReceive(accounts: [account])
        f.presenter.modalPickerDidSelectModelAtIndex(-1, context: f.router.selections[0].2)
        XCTAssertEqual(f.data.state.payoutAccount?.accountId, account.accountId)
        XCTAssertEqual(StakingAmountPresenterFixture.destination(f.data.state.rewardDestination), "restake")
    }

    func testPickerIndexBeyondAccountsDoesNotChangePayout() throws {
        let f = StakingAmountPresenterFixture()
        let account = try XCTUnwrap(f.data.state.payoutAccount)
        f.presenter.didReceive(accounts: [account])
        f.presenter.modalPickerDidSelectModelAtIndex(1, context: f.router.selections[0].2)
        XCTAssertEqual(f.data.state.payoutAccount?.accountId, account.accountId)
        XCTAssertEqual(StakingAmountPresenterFixture.destination(f.data.state.rewardDestination), "restake")
    }
}
