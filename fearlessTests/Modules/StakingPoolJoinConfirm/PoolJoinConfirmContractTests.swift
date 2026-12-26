import XCTest
import BigInt
import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

@MainActor
private final class PoolJoinConfirmContractFixture {
    let wallet: fearless.MetaAccountModel
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-join-confirm", symbol: "DOT", precision: 2)
    let pool: StakingPool
    let input = PoolJoinConfirmContractInput()
    let router = PoolJoinConfirmContractRouter()
    let view = PoolJoinConfirmContractView()
    let logger = HistoryInteractorLogger()
    let locale: LocalizationManager
    let factory: StakingPoolJoinConfirmViewModelFactory
    let balances: BalanceViewModelFactory
    let presenter: StakingPoolJoinConfirmPresenter
    let failure = NSError(domain: "pool-join-confirm", code: 17)

    init(id: String = "17", name: String = "Synthetic pool", hasAccount: Bool = true, load: Bool = true) throws {
        wallet = PoolManageIOModels.wallet(hasAccount: hasAccount)
        let original = try PoolManageIOModels.pool(id)
        pool = StakingPool(id: id, info: original.info, name: name)
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        factory = StakingPoolJoinConfirmViewModelFactory(
            chainAsset: asset, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
        )
        balances = BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        presenter = StakingPoolJoinConfirmPresenter(
            interactor: input, router: router, localizationManager: locale,
            viewModelFactory: factory, inputAmount: Decimal(1234) / 100,
            pool: pool, wallet: wallet, chainAsset: asset,
            balanceViewModelFactory: balances, logger: logger, submissionAuthorizer: CovHSendConfirmAuthorizer()
        )
        if load {
            presenter.didLoad(view: view)
        }
    }

    func fee(_ value: BigUInt = 123) {
        presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: value)))
    }

    func nomination(empty: Bool = false) throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: [
            "targets": empty ? [] : [Data(repeating: 2, count: 32).base64EncodedString()],
            "submittedIn": "9"
        ]))
    }

    func expectedAmount(locale: Locale) -> String {
        let formatter = AssetBalanceFormatterFactory().createTokenFormatter(for: asset.assetDisplayInfo, usageCase: .detailsCrypto)
        return formatter.value(for: locale).stringFromDecimal(Decimal(1234) / 100) ?? ""
    }
}

private final class PoolJoinConfirmContractInput: StakingPoolJoinConfirmInteractorInput {
    weak var output: StakingPoolJoinConfirmInteractorOutput?
    var setups = 0
    var estimates = 0
    var submissions = 0
    var accounts: [AccountId] = []
    var estimateHandler: (() -> Void)?
    func setup(with output: StakingPoolJoinConfirmInteractorOutput) {
        self.output = output; setups += 1
    }

    func estimateFee() {
        estimates += 1; estimateHandler?()
    }

    func submit() {
        submissions += 1
    }

    func fetchPoolNomination(poolStashAccountId: AccountId) {
        accounts.append(poolStashAccountId)
    }
}

private final class PoolJoinConfirmContractView: UIViewController, StakingPoolJoinConfirmViewInput {
    var models: [StakingPoolJoinConfirmViewModel] = []
    var fees: [BalanceViewModelProtocol?] = []
    var starts = 0
    var stops = 0
    var startHandler: (() -> Void)?
    var stopHandler: (() -> Void)?
    var latestFee: BalanceViewModelProtocol? {
        fees.last ?? nil
    }

    func didReceive(feeViewModel: BalanceViewModelProtocol?) {
        fees.append(feeViewModel)
    }

    func didReceive(confirmViewModel: StakingPoolJoinConfirmViewModel) {
        models.append(confirmViewModel)
    }

    func didStartLoading() {
        starts += 1
        startHandler?()
    }

    func didStopLoading() {
        stops += 1
        stopHandler?()
    }
}

private final class PoolJoinConfirmContractRouter: StakingPoolJoinConfirmRouterInput {
    var completions: [(ControllerBackedProtocol?, String)] = []
    var errors: [Error] = []
    var errorViews: [ControllerBackedProtocol?] = []
    var errorLocales: [Locale?] = []
    var fallbackViews: [ControllerBackedProtocol] = []
    var dismissals: [ControllerBackedProtocol?] = []
    var handled = true
    func finish(view _: ControllerBackedProtocol?) {
        XCTFail("Unexpected finish route")
    }

    func complete(on view: ControllerBackedProtocol?, title: String) {
        completions.append((view, title))
    }

    func present(error: Error, from view: ControllerBackedProtocol?, locale: Locale?) -> Bool {
        errors.append(error); errorViews.append(view); errorLocales.append(locale); return handled
    }

    func presentExtrinsicFailed(from view: ControllerBackedProtocol, locale _: Locale?) {
        fallbackViews.append(view)
    }

    func dismiss(view: ControllerBackedProtocol?) {
        dismissals.append(view)
    }
}

@MainActor
final class PoolJoinConfirmPresenterContractTests: XCTestCase {
    func testLoadConnectsOutputAndRequestsOneFeeWithoutSubmitting() throws {
        let f = try PoolJoinConfirmContractFixture()
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertEqual(f.input.estimates, 1)
        XCTAssertEqual(f.input.submissions, 0)
        XCTAssertEqual(f.view.models.count, 1)
        XCTAssertNil(f.view.latestFee)
    }

    func testSynchronousEstimateIsNotOverwrittenByPendingFee() throws {
        let f = try PoolJoinConfirmContractFixture(load: false)
        f.input.estimateHandler = { [weak input = f.input] in
            input?.output?.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        }
        f.presenter.didLoad(view: f.view)
        XCTAssertEqual(f.view.latestFee?.amount, f.balances.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "en")).amount)
        XCTAssertEqual(f.input.estimates, 1)
    }

    func testInitialModelUsesRealAmountWalletAddressAndSelectedPool() throws {
        let f = try PoolJoinConfirmContractFixture()
        let model = try XCTUnwrap(f.view.models.last)
        XCTAssertTrue(model.amountAttributedString.string.contains(f.expectedAmount(locale: Locale(identifier: "en"))))
        XCTAssertEqual(model.accountNameString, f.wallet.name)
        let address = try XCTUnwrap(f.wallet.fetch(for: f.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(model.accountAddressString, address)
        XCTAssertEqual(model.selectedPoolName, "Synthetic pool")
        XCTAssertFalse(model.poolHasNoValidators)
    }

    func testUnnamedPoolUsesItsIdWithoutLosingAmountOrWallet() throws {
        let f = try PoolJoinConfirmContractFixture(name: "")
        XCTAssertEqual(f.view.models.last?.selectedPoolName, "17")
        XCTAssertEqual(f.view.models.last?.accountNameString, f.wallet.name)
        XCTAssertFalse(try XCTUnwrap(f.view.models.last).amountAttributedString.string.isEmpty)
    }

    func testMissingAccountProducesAnEmptyAddressWithoutInventingOne() throws {
        let f = try PoolJoinConfirmContractFixture(hasAccount: false)
        XCTAssertEqual(f.view.models.last?.accountAddressString, "")
        XCTAssertEqual(f.view.models.last?.selectedPoolName, "Synthetic pool")
    }

    func testUnknownNominationShowsNoWarningUntilNilResponseArrives() throws {
        let f = try PoolJoinConfirmContractFixture()
        XCTAssertFalse(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        f.presenter.didReceive(nomination: nil)
        XCTAssertTrue(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        XCTAssertEqual(f.view.models.count, 2)
    }

    func testEmptyNominationWarnsAndValidTargetsClearTheWarning() throws {
        let f = try PoolJoinConfirmContractFixture()
        try f.presenter.didReceive(nomination: f.nomination(empty: true))
        XCTAssertTrue(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        try f.presenter.didReceive(nomination: f.nomination())
        XCTAssertFalse(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        XCTAssertEqual(f.view.models.last?.selectedPoolName, "Synthetic pool")
    }

    func testNominationRemovalReplacesThePreviouslyValidWarningState() throws {
        let f = try PoolJoinConfirmContractFixture()
        try f.presenter.didReceive(nomination: f.nomination())
        XCTAssertFalse(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        f.presenter.didReceive(nomination: nil)
        XCTAssertTrue(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        XCTAssertEqual(f.input.submissions, 0)
    }

    func testPalletResponseRequestsTheExactSyntheticStashAccount() throws {
        let f = try PoolJoinConfirmContractFixture()
        XCTAssertTrue(f.input.accounts.isEmpty)
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        let expected = Data([109, 111, 100, 108, 112, 121, 47, 110, 111, 112, 108, 115, 0, 17] + Array(repeating: 0, count: 18))
        XCTAssertEqual(f.input.accounts, [expected])
    }

    func testInvalidPoolIdDoesNotRequestAnUnrelatedStashAccount() throws {
        let f = try PoolJoinConfirmContractFixture(id: "not-a-pool-id")
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        XCTAssertTrue(f.input.accounts.isEmpty)
    }

    func testFailedPalletLookupLogsWithoutFetchingThenRecovers() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.presenter.didReceive(palletIdResult: .failure(f.failure))
        XCTAssertEqual(f.logger.errors.count, 1)
        XCTAssertTrue(f.input.accounts.isEmpty)
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        XCTAssertEqual(f.input.accounts.count, 1)
    }

    func testFeeUsesAssetPrecisionAndZeroIsARealEstimate() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        XCTAssertEqual(f.view.latestFee?.amount, f.balances.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "en")).amount)
        f.fee(0)
        XCTAssertEqual(f.view.latestFee?.amount, f.balances.balanceFromPrice(
            0, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "en")).amount)
    }

    func testFeeFailureClearsPreviousValueAndRecoveryPublishesCurrentFee() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        XCTAssertNotNil(f.view.latestFee)
        f.presenter.didReceiveFee(result: .failure(f.failure))
        XCTAssertNil(f.view.latestFee)
        XCTAssertEqual(f.logger.errors.count, 1)
        f.fee(250)
        XCTAssertEqual(f.view.latestFee?.amount, f.balances.balanceFromPrice(
            Decimal(250) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "en")).amount)
    }

    func testLocalizationRebuildsTheRealAmountAndPreservesNominationWarning() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.presenter.didReceive(nomination: nil)
        let count = f.view.models.count
        f.locale.selectedLocalization = "de"
        f.presenter.applyLocalization()
        XCTAssertGreaterThan(f.view.models.count, count)
        XCTAssertTrue(try XCTUnwrap(f.view.models.last).amountAttributedString.string.contains(f.expectedAmount(locale: Locale(identifier: "de"))))
        XCTAssertTrue(try XCTUnwrap(f.view.models.last).poolHasNoValidators)
        XCTAssertEqual(f.input.estimates, 1)
    }

    func testLocalizationReformatsExistingFeeWithoutMakingAnotherRequest() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.locale.selectedLocalization = "de"
        f.presenter.applyLocalization()
        XCTAssertEqual(f.view.latestFee?.amount, f.balances.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "de")).amount)
        XCTAssertEqual(f.input.estimates, 1)
    }

    func testGeneralErrorLogsWithoutSubmittingOrPresentingCompletion() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.presenter.didReceive(error: f.failure)
        XCTAssertEqual(f.logger.errors.count, 1)
        XCTAssertEqual(f.input.submissions, 0)
        XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testBackDismissesTheCurrentViewWithoutSubmitting() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.presenter.didTapBackButton()
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(try XCTUnwrap(f.router.dismissals.last ?? nil) === f.view)
        XCTAssertEqual(f.input.submissions, 0)
    }

    func testRepeatedConfirmWhilePendingSubmitsAndStartsLoadingOnlyOnce() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.input.submissions, 1)
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testBackFromStartLoadingPreventsTheSubmissionAndFurtherAttempts() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.view.startHandler = { [weak presenter = f.presenter] in
            presenter?.didTapBackButton()
        }
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertEqual(f.input.submissions, 0)
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(try XCTUnwrap(f.router.dismissals.last ?? nil) === f.view)
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertEqual(f.input.submissions, 0)
        XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testSuccessfulSubmissionStopsLoadingAndCompletesOnTheCurrentView() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .success("synthetic-hash"))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertTrue(f.router.completions.last?.0 === f.view)
        XCTAssertEqual(f.router.completions.last?.1, R.string.localizable.commonTransactionSubmitted(preferredLanguages: ["en"]))
        XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testRepeatedSuccessCannotCompleteTwiceOrSubmitAgain() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .success("synthetic-hash"))
        f.presenter.didReceive(extrinsicResult: .success("synthetic-hash"))
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.input.submissions, 1)
    }

    func testUnsolicitedResultBeforeSubmissionCannotCompleteOrShowAnError() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.presenter.didReceive(extrinsicResult: .success("unrequested"))
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertEqual(f.view.stops, 0)
    }

    func testHandledFailureUsesCurrentViewAndLocaleWithoutFallback() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.locale.selectedLocalization = "de"
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual((f.router.errors.last as NSError?)?.code, 17)
        XCTAssertTrue(try XCTUnwrap(f.router.errorViews.last ?? nil) === f.view)
        XCTAssertEqual((f.router.errorLocales.last ?? nil)?.languageCode, "de")
        XCTAssertTrue(f.router.fallbackViews.isEmpty)
    }

    func testUnhandledFailurePresentsExactlyOneFallbackAndNoCompletion() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.router.handled = false
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertEqual(f.router.fallbackViews.count, 1)
        XCTAssertTrue(f.router.fallbackViews.last === f.view)
        XCTAssertTrue(f.router.completions.isEmpty)
    }

    func testBackDuringSubmissionPreventsLateCompletionAndAnotherSubmit() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didTapBackButton()
        XCTAssertEqual(f.router.dismissals.count, 1)
        f.presenter.didReceive(extrinsicResult: .success("late-hash"))
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        f.presenter.didTapConfirmButton()
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertEqual(f.input.submissions, 1)
    }

    func testSuccessFreezesSubmissionBeforeStopLoadingCanReenter() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.view.stopHandler = { [weak presenter = f.presenter] in
            presenter?.didTapConfirmButton()
        }
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .success("reentry-hash"))
        XCTAssertEqual(f.input.submissions, 1)
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.completions.count, 1)
    }

    func testDuplicateFailureIsIgnoredBeforeExplicitRetry() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertEqual(f.view.stops, 1)
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.input.submissions, 2)
        f.presenter.didReceive(extrinsicResult: .success("recovered-hash"))
        XCTAssertEqual(f.router.completions.count, 1)
    }

    func testFailedSubmissionAllowsOneNewAttemptAndSuccessfulRecovery() throws {
        let f = try PoolJoinConfirmContractFixture()
        f.fee()
        f.presenter.didTapConfirmButton()
        f.presenter.didReceive(extrinsicResult: .failure(f.failure))
        f.presenter.didTapConfirmButton()
        f.presenter.didTapConfirmButton()
        XCTAssertEqual(f.input.submissions, 2)
        f.presenter.didReceive(extrinsicResult: .success("retry-hash"))
        XCTAssertEqual(f.router.completions.count, 1)
        XCTAssertEqual(f.view.starts, 2)
        XCTAssertEqual(f.view.stops, 2)
    }
}

private final class PoolJoinConfirmScreenOutput: StakingPoolJoinConfirmViewOutput {
    var loads = 0
    var actions: [String] = []
    func didLoad(view _: StakingPoolJoinConfirmViewInput) {
        loads += 1
    }

    func didTapConfirmButton() {
        actions.append("confirm")
    }

    func didTapBackButton() {
        actions.append("back")
    }
}

@MainActor
private final class PoolJoinConfirmScreenFixture {
    let output = PoolJoinConfirmScreenOutput()
    let locale: LocalizationManager
    let controller: StakingPoolJoinConfirmViewController
    var layout: StakingPoolJoinConfirmViewLayout {
        controller.rootView
    }

    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        controller = StakingPoolJoinConfirmViewController(output: output, localizationManager: locale)
        controller.loadViewIfNeeded()
    }

    func model(warning: Bool, account: String = "Alice", pool: String = "Pool 17") -> StakingPoolJoinConfirmViewModel {
        StakingPoolJoinConfirmViewModel(
            amountAttributedString: NSAttributedString(string: "12.34 DOT"),
            accountNameString: account,
            accountAddressString: "synthetic-public-address",
            selectedPoolName: pool,
            poolHasNoValidators: warning
        )
    }
}

@MainActor
final class PoolJoinConfirmScreenContractTests: XCTestCase {
    func testLoadConnectsOnceAndButtonsDeliverTheirExactActions() throws {
        let f = try PoolJoinConfirmScreenFixture()
        f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
        f.layout.continueButton.sendActions(for: .touchUpInside)
        f.layout.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.actions, ["confirm", "back"])
    }

    func testBindingUpdatesAmountWalletAddressAndPoolTogether() throws {
        let f = try PoolJoinConfirmScreenFixture()
        let model = f.model(warning: false)
        f.controller.didReceive(confirmViewModel: model)
        XCTAssertEqual(f.layout.amountLabel.attributedText, model.amountAttributedString)
        XCTAssertEqual(f.layout.accountView.valueTop.text, "Alice")
        XCTAssertEqual(f.layout.accountView.valueBottom.text, "synthetic-public-address")
        XCTAssertEqual(f.layout.selectedPoolView.valueTop.text, "Pool 17")
        XCTAssertTrue(f.layout.hintView.isHidden)
    }

    func testWarningBecomesVisibleAndHidesAgainWhenValidatorsRecover() throws {
        let f = try PoolJoinConfirmScreenFixture()
        f.controller.didReceive(confirmViewModel: f.model(warning: true))
        XCTAssertFalse(f.layout.hintView.isHidden)
        f.controller.didReceive(confirmViewModel: f.model(warning: false, account: "Bob", pool: "Pool 18"))
        XCTAssertTrue(f.layout.hintView.isHidden)
        XCTAssertEqual(f.layout.accountView.valueTop.text, "Bob")
        XCTAssertEqual(f.layout.selectedPoolView.valueTop.text, "Pool 18")
    }

    func testFeeBindingAndPendingRefreshUseTheActualLoadingIndicator() throws {
        let f = try PoolJoinConfirmScreenFixture()
        let presenter = try PoolJoinConfirmContractFixture()
        presenter.fee()
        let model = try XCTUnwrap(presenter.view.latestFee)
        f.controller.didReceive(feeViewModel: model)
        XCTAssertEqual(f.layout.feeView.tokenLabel.text, model.amount)
        XCTAssertFalse(f.layout.feeView.activityIndicator.isAnimating)
        f.controller.didReceive(feeViewModel: nil)
        XCTAssertNil(f.layout.feeView.tokenLabel.text)
        XCTAssertTrue(f.layout.feeView.activityIndicator.isAnimating)
        f.controller.didReceive(feeViewModel: model)
        XCTAssertEqual(f.layout.feeView.tokenLabel.text, model.amount)
        XCTAssertFalse(f.layout.feeView.activityIndicator.isAnimating)
    }

    func testLocalizationRefreshUpdatesConfirmationAndWarningLabels() throws {
        let f = try PoolJoinConfirmScreenFixture()
        f.locale.selectedLocalization = "ja"
        f.controller.applyLocalization()
        XCTAssertEqual(f.layout.locale.languageCode, "ja")
        XCTAssertEqual(f.layout.accountView.titleLabel.text, R.string.localizable.transactionDetailsFrom(preferredLanguages: ["ja"]))
        XCTAssertEqual(f.layout.selectedPoolView.titleLabel.text, R.string.localizable.poolStakingSelectedPool(preferredLanguages: ["ja"]))
        XCTAssertEqual(f.layout.feeView.titleLabel.text, R.string.localizable.commonNetworkFee(preferredLanguages: ["ja"]))
        XCTAssertEqual(f.layout.continueButton.imageWithTitleView?.title, R.string.localizable.commonConfirm(preferredLanguages: ["ja"]))
        XCTAssertEqual(f.layout.hintView.detailsLabel.text, R.string.localizable.poolJoinNoValidatorsMessage(preferredLanguages: ["ja"]))
    }

    func testVisibleWarningAndConfirmButtonStayOutsideScrollableContent() throws {
        let f = try PoolJoinConfirmScreenFixture()
        f.controller.didReceive(confirmViewModel: f.model(warning: true))
        for width: CGFloat in [320, 430] {
            f.layout.frame = CGRect(x: 0, y: 0, width: width, height: 844)
            f.layout.setNeedsLayout()
            f.layout.layoutIfNeeded()
            XCTAssertGreaterThan(f.layout.contentView.frame.height, 0)
            XCTAssertGreaterThan(f.layout.hintView.frame.height, 0)
            XCTAssertLessThanOrEqual(f.layout.contentView.frame.maxY, f.layout.hintView.frame.minY)
            XCTAssertLessThanOrEqual(f.layout.hintView.frame.maxY, f.layout.continueButton.frame.minY)
            XCTAssertLessThanOrEqual(f.layout.continueButton.frame.maxY, f.layout.bounds.height)
        }
    }
}
