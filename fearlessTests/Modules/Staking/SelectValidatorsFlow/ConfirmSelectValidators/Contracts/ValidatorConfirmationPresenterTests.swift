import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ValidatorConfirmationPresenterTests: XCTestCase {
    func testSetupQuotesActualBuilderForEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let f = try ValidatorConfirmationPresentationFixture(mode)
            XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.input.fees.count, 1)
            let builder = SelectConfirmBuilder()
            _ = try XCTUnwrap(f.input.fees.first ?? nil)(builder)
            let expected: [String]
            switch mode {
            case .relayExisting: expected = ["nominate"]
            case .relayInitiated: expected = ["bond", "nominate"]
            case .poolExisting, .poolInitiated: expected = ["poolNominate"]
            case .parachain: expected = ["delegate"]
            }
            XCTAssertEqual(builder.calls, expected)
        }
    }

    func testSetupPublishesMissingFeeAndThenActualReplacementQuote() throws {
        let f = try ValidatorConfirmationPresentationFixture(ready: false)
        XCTAssertEqual(f.view.fees.count, 1); XCTAssertNil(f.view.fees.last ?? nil)
        f.handle.fee(RuntimeDispatchInfo(feeValue: 125))
        XCTAssertEqual(f.view.fees.count, 2)
        XCTAssertTrue(try XCTUnwrap(f.view.fees.last ?? nil).amount.contains("1.25"))
    }

    func testActualStatePublishesConfirmationAndAssetThroughPresenter() throws {
        let f = try ValidatorConfirmationPresentationFixture(.relayInitiated)
        f.presenter.provideConfirmationState(viewModelState: f.handle.state)
        XCTAssertEqual(f.view.confirmations.count, 1); XCTAssertEqual(f.view.assets.count, 1)
        XCTAssertEqual(f.view.confirmations[0].senderName, f.data.data.wallet.name)
        XCTAssertEqual(f.view.confirmations[0].validatorsCount, 2)
        XCTAssertEqual(f.view.assets[0].symbol, "TST")
    }

    func testHintPublicationWaitsForActualStakingDuration() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.provideHints(viewModelState: f.handle.state); XCTAssertTrue(f.view.hints.isEmpty)
        let state = try XCTUnwrap(f.handle.state as? SelectConfirmRelayState)
        state.didReceiveStakingDuration(result: .success(StakingDuration(session: 3600, era: 21600, unlocking: 2_419_200)))
        XCTAssertEqual(f.view.hints.count, 1); XCTAssertEqual(f.view.hints[0].count, 4)
        XCTAssertTrue(f.view.hints[0][0].title.contains("6"))
    }

    func testAccountUpdatePublishesSpendableBalanceAndMissingAccountClearsIt() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.didReceiveAccountInfo(result: .success(f.data.data.account(free: 10000, frozen: 125)))
        XCTAssertEqual(f.presenter.balance, Decimal(9875) / 100)
        XCTAssertEqual(f.view.assets.count, 1)
        f.presenter.didReceiveAccountInfo(result: .success(nil))
        XCTAssertEqual(f.presenter.balance, 0); XCTAssertEqual(f.view.assets.count, 2)
    }

    func testAccountFailurePreservesErrorIdentityWithoutPublishingBalance() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.didReceiveAccountInfo(result: .failure(f.data.data.error))
        XCTAssertEqual(f.router.errors.count, 1); XCTAssertTrue((f.router.errors[0] as NSError) === f.data.data.error)
        XCTAssertNil(f.presenter.balance); XCTAssertTrue(f.view.assets.isEmpty)
    }

    func testTypedErrorsUseTheirSpecificPresentationRoutes() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        for error: SelectValidatorsConfirmError in [.notEnoughFunds, .feeNotReceived, .missingController(address: "review-controller"), .extrinsicFailed] {
            f.presenter.didReceiveError(error: error)
        }
        XCTAssertEqual(f.router.typedErrors, ["balance", "fee", "controller:review-controller", "extrinsic"])
        XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testWalletOptionsUseReviewedAddressChainAndSelectedLocale() throws {
        let explorer = ChainModel.ExternalApiExplorer(type: .subscan, types: [.address], url: "https://synthetic.invalid/{type}/{value}")
        let chain = ChainModel(rank: nil, disabled: false, chainId: "reviewed-confirm-chain", paraId: nil, name: "Reviewed chain", xcm: nil, nodes: [], addressPrefix: 42, icon: nil, externalApi: .init(explorers: [explorer]), iosMinAppVersion: nil, identityChain: nil)
        let f = try ValidatorConfirmationPresentationFixture(.relayInitiated, presentationChain: chain)
        defer { f.view.presentedControllers.removeAll() }
        f.view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        f.presenter.selectWalletAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(f.view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), f.data.data.wallet.fetch(for: f.data.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(alert.actions.map(\.title), [R.string.localizable.commonCopyAddress(preferredLanguages: ["de"]), explorer.type.actionTitle().value(for: Locale(identifier: "de")), R.string.localizable.commonCancel(preferredLanguages: ["de"])])
        XCTAssertEqual(alert.actions.last?.style, .cancel)
    }

    func testMissingPayoutAndCollatorAddressesNeverOpenAccountSheet() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        defer { f.view.presentedControllers.removeAll() }
        f.presenter.selectPayoutAccount(); f.presenter.selectCollatorAccount()
        XCTAssertTrue(f.view.presentedControllers.isEmpty)
        f.presenter.selectWalletAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        XCTAssertNotNil(f.view.presentedControllers.first as? UIAlertController)
    }

    func testParachainAccountOptionsUseSelectedCollator() throws {
        let f = try ValidatorConfirmationPresentationFixture(.parachain)
        defer { f.view.presentedControllers.removeAll() }
        f.presenter.selectCollatorAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(f.view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), "collator")
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.actions.map(\.title), [R.string.localizable.commonCopyAddress(preferredLanguages: ["en"]), R.string.localizable.commonCancel(preferredLanguages: ["en"])])
    }

    func testDetachedViewCannotOpenAccountOptions() throws {
        let f = try ValidatorConfirmationPresentationFixture(.parachain)
        defer { f.view.presentedControllers.removeAll() }
        f.presenter.selectCollatorAccount()
        XCTAssertEqual(f.view.presentedControllers.count, 1)
        f.view.presentedControllers.removeAll()
        f.presenter.view = nil; f.presenter.selectWalletAccount(); f.presenter.selectCollatorAccount()
        XCTAssertTrue(f.view.presentedControllers.isEmpty)
    }

    func testFeeParameterChangeRequestsNewActualBuilder() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.feeParametersUpdated()
        XCTAssertEqual(f.input.fees.count, 2)
        let b = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.fees.last ?? nil)(b)
        XCTAssertEqual(b.calls, ["nominate"])
    }

    func testValidatedProceedSubmitsEachFlowBuilderWithoutSigningInTest() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let f = try ValidatorConfirmationPresentationFixture(mode)
            f.presenter.proceed(); XCTAssertEqual(f.input.submissions.count, 1)
            let b = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.submissions.first ?? nil)(b)
            XCTAssertFalse(b.calls.isEmpty)
        }
    }

    func testInsufficientBalancePreventsSubmission() throws {
        let f = try ValidatorConfirmationPresentationFixture(.relayInitiated)
        f.handle.account(.success(f.data.data.account(free: 1)))
        f.presenter.proceed(); XCTAssertTrue(f.input.submissions.isEmpty)
        XCTAssertFalse(f.data.data.validation.presenter.messages.isEmpty)
    }

    func testRepeatedProceedWhileSubmissionPendingDoesNotSubmitTwice() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.presenter.proceed()
        XCTAssertEqual(f.input.submissions.count, 1)
    }

    func testDetachedViewCannotStartSubmission() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.view = nil; f.presenter.proceed()
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testSuccessfulSubmissionRoutesExactHashAndCompletesOnce() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.handle.started(); f.handle.completed("confirmed-hash")
        XCTAssertEqual(f.view.starts, 1); XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertEqual(f.router.completions.first?.0.chain.chainId, f.data.data.asset.chain.chainId)
        XCTAssertEqual(f.router.completions.first?.1, "confirmed-hash")
        XCTAssertTrue(f.router.completions.first?.2 === f.view)
        f.handle.completed("duplicate-hash")
        XCTAssertEqual(f.router.completions.count, 1); XCTAssertEqual(f.view.stops, 1)
    }

    func testFailureStopsLoadingAndPermitsExplicitRetry() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.handle.started(); f.handle.failed(f.data.data.error)
        XCTAssertEqual(f.view.starts, 1); XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.errors.count, 1); XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.proceed(); XCTAssertEqual(f.input.submissions.count, 2)
    }

    func testUnsolicitedCompletionCannotNavigate() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.handle.completed("unsolicited")
        XCTAssertTrue(f.router.completions.isEmpty); XCTAssertEqual(f.view.stops, 0)
    }

    func testCompletionAfterViewDetachesCannotNavigate() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.handle.started(); f.presenter.view = nil; f.handle.completed("late-hash")
        XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testEveryStateReleasesPresenterAfterItsScreenOwnerEnds() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.ready(mode)
            weak var weakPresenter: SelectValidatorsConfirmPresenter?
            autoreleasepool {
                let p = SelectValidatorsConfirmPresenter(interactor: ValidatorConfirmationPresentationInput(), wireframe: ValidatorConfirmationPresentationRouter(), viewModelFactory: f.factory(mode), viewModelState: h.state, dataValidatingFactory: f.data.validation.factory, chainAsset: f.data.asset, wallet: f.data.wallet)
                weakPresenter = p; p.setup()
            }
            XCTAssertNil(weakPresenter, "State must observe its presenter weakly: \(mode)")
        }
    }

    func testPayoutOptionsPresentExactSeparateRecipient() throws {
        let f = ValidatorConfirmationFixture(); let state = f.data.relayInitiated(payout: true)
        f.data.setup(state.didSetup)
        let view = ValidatorConfirmationPresentationView()
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        defer { view.presentedControllers.removeAll() }
        let p = SelectValidatorsConfirmPresenter(interactor: ValidatorConfirmationPresentationInput(), wireframe: ValidatorConfirmationPresentationRouter(), viewModelFactory: f.factory(.relayInitiated), viewModelState: state, dataValidatingFactory: f.data.validation.factory, chainAsset: f.data.asset, wallet: f.data.wallet)
        p.view = view; p.setup(); p.selectPayoutAccount()
        XCTAssertEqual(view.presentedControllers.count, 1)
        let alert = try XCTUnwrap(view.presentedControllers.first as? UIAlertController)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), f.data.payout.toAddress())
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.actions.map(\.title), [R.string.localizable.commonCopyAddress(preferredLanguages: ["en"]), R.string.localizable.commonCancel(preferredLanguages: ["en"])])
    }

    func testCompletionCannotBeDeliveredToReplacementScreen() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        let replacement = ValidatorConfirmationPresentationView()
        f.presenter.proceed(); f.handle.started(); f.presenter.view = replacement
        f.handle.completed("old-screen-hash")
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertEqual(replacement.starts, 0); XCTAssertEqual(replacement.stops, 0)
    }

    func testDetachingDuringStopLoadingPreventsCompletionNavigation() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.view.onStop = { f.presenter.view = nil }
        defer { f.view.onStop = nil }
        f.presenter.proceed(); f.handle.started(); f.handle.completed("detached-during-stop")
        XCTAssertEqual(f.view.stops, 1); XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testDuplicateStartCallbackShowsLoadingOnlyOnce() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.handle.started(); f.handle.started()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.view.starts, 1)
        f.handle.completed("accepted-once")
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.map { $0.1 }, ["accepted-once"])
    }

    func testUnsolicitedStartDoesNotShowLoading() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.handle.started()
        XCTAssertEqual(f.view.starts, 0)
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testReentrantStopCannotCompleteOrSubmitAnotherNomination() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.view.onStop = {
            f.view.onStop = nil
            f.handle.completed("reentrant-hash")
            f.presenter.proceed()
        }
        defer { f.view.onStop = nil }
        f.presenter.proceed(); f.handle.started(); f.handle.completed("original-hash")
        XCTAssertEqual(f.view.starts, 1); XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.router.completions.map { $0.1 }, ["original-hash"])
    }

    func testLateFailureCannotReachReplacementAndReplacementCanRetry() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        let replacement = ValidatorConfirmationPresentationView()
        f.presenter.proceed(); f.handle.started(); f.presenter.view = replacement
        f.handle.failed(f.data.data.error)
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertTrue(f.router.typedErrors.isEmpty)
        XCTAssertEqual(replacement.starts, 0); XCTAssertEqual(replacement.stops, 0)
        f.presenter.proceed(); f.handle.started(); f.handle.completed("replacement-hash")
        XCTAssertEqual(f.input.submissions.count, 2)
        XCTAssertEqual(replacement.starts, 1); XCTAssertEqual(replacement.stops, 1)
        XCTAssertEqual(f.router.completions.map { $0.1 }, ["replacement-hash"])
        XCTAssertTrue(f.router.completions.first?.2 === replacement)
    }

    func testDetachedScreenDoesNotPresentGenericOrTypedErrors() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.view = nil
        f.presenter.didReceiveError(error: f.data.data.error)
        f.presenter.didReceiveError(error: SelectValidatorsConfirmError.extrinsicFailed)
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertTrue(f.router.typedErrors.isEmpty)
    }

    func testSuccessfulNominationCannotBeSubmittedAgainWhileScreenRemainsAttached() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        f.presenter.proceed(); f.handle.started(); f.handle.completed("completed-hash")
        XCTAssertTrue(f.presenter.view === f.view)
        f.presenter.proceed(); f.handle.started()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(f.view.starts, 1); XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.map { $0.1 }, ["completed-hash"])
    }

    func testMissingAccountNeverSubmitsNilBuilderAndDoesNotConsumeRetry() throws {
        let f = ValidatorConfirmationFixture()
        let missingAccount = fearless.MetaAccountModel(
            metaId: "confirmation-missing-account", name: "No chain account",
            substrateAccountId: nil, substrateCryptoType: 0, substratePublicKey: nil,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [],
            assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
        let state = SelectValidatorsConfirmRelaychainInitiatedViewModelState(
            targets: f.data.targets, maxTargets: 16, initiatedBonding: f.data.bonding(payout: false),
            chainAsset: f.data.asset, wallet: missingAccount,
            dataValidatingFactory: f.data.validation.factory, callFactory: f.data.calls
        )
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 125))
        state.didReceiveAccountInfo(result: .success(f.data.account(free: 10000)))
        for validator in state.validators(using: f.locale) {
            XCTAssertNil(validator.validate(notifying: f.data.validation.delegate))
        }
        XCTAssertNil(state.createExtrinsicBuilderClosure())
        let view = ValidatorConfirmationPresentationView()
        let input = ValidatorConfirmationPresentationInput()
        let router = ValidatorConfirmationPresentationRouter()
        let presenter = SelectValidatorsConfirmPresenter(
            interactor: input, wireframe: router, viewModelFactory: f.factory(.relayInitiated),
            viewModelState: state, dataValidatingFactory: f.data.validation.factory,
            chainAsset: f.data.asset, wallet: missingAccount
        )
        presenter.view = view; presenter.setup()
        presenter.proceed(); presenter.proceed()
        XCTAssertTrue(input.submissions.isEmpty)
        XCTAssertEqual(router.typedErrors, ["extrinsic", "extrinsic"])
        XCTAssertEqual(view.starts, 0); XCTAssertEqual(view.stops, 0)

        let valid = try ValidatorConfirmationPresentationFixture(.relayInitiated)
        valid.presenter.proceed()
        XCTAssertEqual(valid.input.submissions.count, 1)
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(valid.input.submissions.first ?? nil)(builder)
        XCTAssertEqual(builder.calls, ["bond", "nominate"])
    }

    func testSuccessForReplacedScreenClosesNominationWithoutRoutingToReplacement() throws {
        let f = try ValidatorConfirmationPresentationFixture()
        let replacement = ValidatorConfirmationPresentationView()
        f.presenter.proceed(); f.handle.started(); f.presenter.view = replacement
        f.handle.completed("old-owner-success")
        XCTAssertTrue(f.router.completions.isEmpty)
        f.presenter.proceed(); f.handle.started()
        XCTAssertEqual(f.input.submissions.count, 1)
        XCTAssertEqual(replacement.starts, 0); XCTAssertEqual(replacement.stops, 0)
        XCTAssertTrue(f.router.completions.isEmpty)
    }
}
