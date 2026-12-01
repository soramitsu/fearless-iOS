import BigInt
import Foundation
import XCTest
@testable import fearless

final class RewardDestSetupPresenterTests: XCTestCase {
    func testSetupClearsLoadingModelsBeforeStartingSubscriptions() {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.setup()
        XCTAssertEqual(fixture.input.setups, 1)
        XCTAssertEqual(fixture.view.rewards.count, 1); XCTAssertNil(fixture.view.rewards[0])
        XCTAssertEqual(fixture.view.fees.count, 1); XCTAssertNil(fixture.view.fees[0])
    }

    func testRewardModelWaitsForCalculatorLedgerAndOriginalDestination() throws {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.didReceiveCalculator(result: .success(fixture.engine))
        fixture.presenter.didReceiveStakingLedger(result: .success(try fixture.ledger()))
        XCTAssertTrue(fixture.models.inputs.isEmpty)
        fixture.presenter.didReceiveRewardDestinationAccount(result: .success(.restake))
        XCTAssertFalse(try fixture.model().canApply)
        XCTAssertEqual(fixture.models.inputs.last?.bonded, 100)
        XCTAssertEqual(fixture.input.estimates, [.restake])
    }

    func testSoraRewardModelMakesUnsupportedRestakeUnavailable() throws {
        let fixture = RewardDestSetupFixture(sora: true)
        XCTAssertTrue(fixture.asset.chain.isSora)
        try fixture.ready()
        let model = try fixture.model().selectionViewModel.value(for: Locale(identifier: "en"))
        XCTAssertFalse(try XCTUnwrap(model.rewardViewModel).restakeAvailable)
    }

    func testPayoutPrefersStashAndRoutesTheSelectedChainAssetAndWallet() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.selectPayoutWithFee()
        XCTAssertEqual(
            fixture.input.estimates.last,
            .payout(account: try XCTUnwrap(fixture.account().toAddress()))
        )
        XCTAssertTrue(try fixture.model().canApply)
        fixture.presenter.proceed()
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(route.destination.payoutAccount?.accountId, try fixture.account().accountId)
        XCTAssertEqual(route.chain.chainId, fixture.asset.chain.chainId)
        XCTAssertEqual(route.asset.id, fixture.asset.asset.id); XCTAssertEqual(
            route.wallet.metaId,
            fixture.wallet.metaId
        )
        XCTAssertTrue(route.view === fixture.view)
    }

    func testPayoutFallsBackToControllerWhenStashWalletIsUnavailable() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.didReceiveStash(result: .success(nil)); fixture.presenter.selectPayoutDestination()
        XCTAssertEqual(
            fixture.input.estimates.last,
            .payout(account: try XCTUnwrap(fixture.account(fixture.otherWallet).toAddress()))
        )
    }

    func testPayoutWithNoAvailableWalletDoesNotInventAnAccountOrEstimate() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.didReceiveStash(result: .success(nil)); fixture.presenter
            .didReceiveController(result: .success(nil))
        let count = fixture.input.estimates.count
        fixture.presenter.selectPayoutDestination()
        XCTAssertEqual(fixture.input.estimates.count, count)
        XCTAssertFalse(try fixture.model().canApply)
    }

    func testReturningToOriginalRestakeDisablesApply() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.selectPayoutDestination(); XCTAssertTrue(try fixture.model().canApply)
        fixture.presenter.selectRestakeDestination(); XCTAssertFalse(try fixture.model().canApply)
        XCTAssertEqual(fixture.input.estimates.last, .restake)
    }

    func testNewOnChainDestinationPreservesTheUsersPendingChoice() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.selectPayoutDestination()
        fixture.presenter
            .didReceiveRewardDestinationAccount(result: .success(.payout(
                account: try fixture
                    .account(fixture.otherWallet)
            )))
        XCTAssertEqual(
            fixture.models.inputs.last?.selected?.payoutAccount?.accountId,
            try fixture.account().accountId
        )
        XCTAssertTrue(try fixture.model().canApply)
    }

    func testExternalPayoutAddressCanRenderWithoutAStoredWallet() throws {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.didReceiveCalculator(result: .success(fixture.engine))
        fixture.presenter.didReceiveStakingLedger(result: .success(try fixture.ledger()))
        let address = try XCTUnwrap(fixture.account(fixture.otherWallet).toAddress())
        fixture.presenter.didReceiveRewardDestinationAddress(result: .success(.payout(account: address)))
        XCTAssertEqual(fixture.models.inputs.last?.original, .payout(account: address))
        XCTAssertNil(fixture.models.inputs.last?.selected)
        XCTAssertFalse(try fixture.model().canApply)
    }

    func testAccountPickerReceivesCurrentSelectionAndReturnsChosenAccount() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.selectPayoutAccount(); XCTAssertEqual(fixture.input.fetches, 1)
        let accounts = try [fixture.account(), fixture.account(fixture.otherWallet)]
        fixture.presenter.didReceiveAccounts(result: .success(accounts))
        XCTAssertEqual(fixture.router.accounts.map(\.accountId), accounts.map(\.accountId))
        XCTAssertEqual(fixture.router.selected?.accountId, accounts[0].accountId)
        try XCTUnwrap(fixture.router.picker).modalPickerDidSelectModelAtIndex(1, context: fixture.router.context)
        XCTAssertEqual(fixture.input.estimates.last, .payout(account: try XCTUnwrap(accounts[1].toAddress())))
    }

    func testUnrelatedPickerContextDoesNotChangeSelection() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        let count = fixture.input.estimates.count
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: NSObject())
        XCTAssertEqual(fixture.input.estimates.count, count)
    }

    func testNominationAndBondChangesRecalculateRewardsUsingActiveBond() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.didReceiveNomination(result: .success(try fixture.nomination()))
        XCTAssertEqual(fixture.models.inputs.last?.nomination?.targets, [RewardEngineFixture.first])
        fixture.presenter.didReceiveStakingLedger(result: .success(try fixture.ledger(active: 500)))
        XCTAssertEqual(fixture.models.inputs.last?.bonded, 5)
        fixture.presenter.didReceiveStakingLedger(result: .success(nil))
        XCTAssertNil(fixture.view.rewards.last ?? nil)
    }

    func testFeeUpdatesUseAssetPrecisionAndRecoverAfterFailure() throws {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        let first = try XCTUnwrap(fixture.view.fees.last ?? nil).value(for: Locale(identifier: "en"))
        XCTAssertTrue(first.amount.contains("1.23"))
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 234)))
        let recovered = try XCTUnwrap(fixture.view.fees.last ?? nil).value(for: Locale(identifier: "en"))
        XCTAssertTrue(recovered.amount.contains("2.34"))
        XCTAssertFalse(recovered.amount.contains("1.23"))
    }

    func testMissingControllerBlocksNavigationEvenWithFeeAndBalance() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveController(result: .success(nil)); fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty); XCTAssertFalse(fixture.validation.presenter.messages.isEmpty)
    }

    func testMissingFeeRequestsANewEstimateAndDoesNotNavigate() throws {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.didReceiveController(result: .success(try fixture.account()))
        fixture.presenter.selectRestakeDestination()
        let count = fixture.input.estimates.count
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.input.estimates.count, count + 1); XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testInsufficientAndMissingBalanceBlockUntilAValidUpdateArrives() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        for balance: BigUInt? in [50, nil] {
            fixture.presenter.didReceiveAccountInfo(result: .success(balance.map { AccountInfo(ethBalance: $0) }))
            fixture.presenter.proceed(); XCTAssertTrue(fixture.router.routes.isEmpty)
        }
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100)))
        fixture.presenter.proceed(); XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testLearnMoreUsesConfiguredURLAndRequiresAttachedView() {
        let fixture = RewardDestSetupFixture()
        fixture.presenter
            .displayLearnMore(); XCTAssertEqual(fixture.router.urls, [ApplicationConfig.shared.learnPayoutURL])
        fixture.presenter.view = nil; fixture.presenter
            .displayLearnMore(); XCTAssertEqual(fixture.router.urls.count, 1)
    }

    func testAccountLookupFailureDoesNotOpenPickerAndCanRecover() throws {
        let fixture = RewardDestSetupFixture()
        fixture.presenter.didReceiveAccounts(result: .failure(fixture.failure))
        XCTAssertNil(fixture.router.picker); XCTAssertEqual(fixture.logger.errors.count, 1)
        fixture.presenter.didReceiveAccounts(result: .success([try fixture.account()]))
        XCTAssertEqual(fixture.router.accounts.count, 1)
    }
}
