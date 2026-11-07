import XCTest

class StakingPoolJoinConfigTests: XCTestCase {

    override func setUp() {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDown() {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        throw XCTSkip("Placeholder test: to be implemented")
    }
}

import BigInt
import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

@MainActor
private final class PoolJoinConfigContractFixture {
    let wallet = PoolCreateContractFixture.wallet("joiner", byte: 7)
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-join-config-contract", symbol: "DOT", precision: 2)
    let input = PoolJoinConfigContractInput()
    let router = PoolJoinConfigContractRouter()
    let view = PoolJoinConfigContractView()
    let validators = StakingValidatorFixture()
    let logger = HistoryInteractorLogger()
    let accounts = PoolJoinConfigAccountFactory()
    let locale: LocalizationManager
    let balanceFactory: BalanceViewModelFactory
    let presenter: StakingPoolJoinConfigPresenter
    let failure = NSError(domain: "pool-join-config-contract", code: 7)

    init(amount: Decimal? = nil, load: Bool = true) throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        balanceFactory = BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        presenter = StakingPoolJoinConfigPresenter(
            interactor: input, router: router, localizationManager: locale,
            balanceViewModelFactory: balanceFactory, accountViewModelFactory: accounts,
            wallet: wallet, chainAsset: asset, logger: logger,
            dataValidatingFactory: validators.factory, amount: amount
        )
        if load {
            presenter.didLoad(view: view)
        }
    }

    func ready(amount: Decimal = 10, balance: BigUInt = 10000, fee: BigUInt? = 100) {
        presenter.didReceiveMinBond(500)
        presenter.didReceive(existentialDepositResult: .success(100))
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: balance)))
        presenter.updateAmount(amount)
        if let fee {
            presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee)))
        }
    }
}

private final class PoolJoinConfigContractInput: StakingPoolJoinConfigInteractorInput {
    weak var output: StakingPoolJoinConfigInteractorOutput?
    var setups = 0
    var estimates = 0
    func setup(with output: StakingPoolJoinConfigInteractorOutput) {
        self.output = output
        setups += 1
    }

    func estimateFee() {
        estimates += 1
    }
}

private final class PoolJoinConfigAccountFactory: AccountViewModelFactoryProtocol {
    var addresses: [String] = []
    var locales: [Locale] = []
    func buildViewModel(title: String, address: String, locale: Locale) -> AccountViewModel {
        addresses.append(address)
        locales.append(locale)
        return AccountViewModel(title: title, name: address, icon: nil)
    }

    func buildViewModel(title: String, address: String, name: String?, locale: Locale) -> AccountViewModel {
        addresses.append(address)
        locales.append(locale)
        return AccountViewModel(title: title, name: name ?? address, icon: nil)
    }
}

private final class PoolJoinConfigContractRouter: StakingPoolJoinConfigRouterInput {
    struct Route {
        let view: ControllerBackedProtocol?
        let asset: ChainAsset
        let wallet: fearless.MetaAccountModel
        let amount: Decimal
    }

    var routes: [Route] = []
    var dismissals = 0
    func presentPoolsList(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: fearless.MetaAccountModel,
        inputAmount: Decimal
    ) {
        routes.append(Route(view: view, asset: chainAsset, wallet: wallet, amount: inputAmount))
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}

private final class PoolJoinConfigContractView: UIViewController, StakingPoolJoinConfigViewInput {
    var accounts: [AccountViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var amounts: [IAmountInputViewModel] = []
    var locales: [Locale] = []
    var fees: [BalanceViewModelProtocol?] = []
    var latestFee: BalanceViewModelProtocol? {
        fees.last ?? nil
    }

    func didReceiveAccountViewModel(_ model: AccountViewModel) {
        accounts.append(model)
    }

    func didReceiveAssetBalanceViewModel(_ model: AssetBalanceViewModelProtocol) {
        assets.append(model)
    }

    func didReceiveAmountInputViewModel(_ model: IAmountInputViewModel) {
        amounts.append(model)
    }

    func didReceive(locale: Locale) {
        locales.append(locale)
    }

    func didReceiveFeeViewModel(_ model: BalanceViewModelProtocol?) {
        fees.append(model)
    }
}

@MainActor
final class PoolJoinConfigPresenterContractTests: XCTestCase {
    func testLoadWiresOutputPublishesWalletAndRequestsFeeOnce() throws {
        let f = try PoolJoinConfigContractFixture()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.estimates, 1)
        XCTAssertEqual(f.accounts.addresses, [f.wallet.name])
        XCTAssertEqual(f.view.accounts.last?.name, "joiner")
        XCTAssertEqual(f.view.locales.last?.languageCode, "en")
        XCTAssertFalse(try XCTUnwrap(f.view.amounts.last).isValid)
        XCTAssertNil(f.view.latestFee)
    }

    func testInitialAbsoluteAmountIsDisplayedWithAssetPrecision() throws {
        let f = try PoolJoinConfigContractFixture(amount: Decimal(string: "12.34"))
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, Decimal(string: "12.34"))
        XCTAssertEqual(f.view.assets.last?.symbol, "DOT")
    }

    func testEditingAbsoluteAmountRequestsFeeWithoutReplacingEditingModel() throws {
        let f = try PoolJoinConfigContractFixture()
        let count = f.view.amounts.count, estimates = f.input.estimates
        f.presenter.updateAmount(Decimal(1234) / 100)
        XCTAssertEqual(f.input.estimates, estimates + 1)
        XCTAssertEqual(f.view.amounts.count, count)
        f.ready(amount: Decimal(1234) / 100)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, Decimal(string: "12.34"))
    }

    func testBackDismissesWithoutOpeningPoolSelection() throws {
        let f = try PoolJoinConfigContractFixture()
        f.presenter.didTapBackButton()
        XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testPercentageWaitsForBothFeeAndDeposit() throws {
        let f = try PoolJoinConfigContractFixture()
        let count = f.view.amounts.count, estimates = f.input.estimates
        f.presenter.selectAmountPercentage(1)
        f.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.view.amounts.count, count)
        XCTAssertEqual(f.input.estimates, estimates)
        f.presenter.didReceive(existentialDepositResult: .success(100))
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)))
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 98)
        XCTAssertEqual(f.input.estimates, estimates + 1)
    }

    func testHalfSelectionDeductsCurrentFeeAndDeposit() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(fee: 200)
        f.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, Decimal(string: "48.5"))
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, Decimal(string: "48.5"))
    }

    func testFullSelectionIsRecalculatedWhenFeeChanges() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 98)
        f.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 300)))
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 96)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 96)
    }

    func testFullSelectionIsRecalculatedWhenBalanceChanges() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.selectAmountPercentage(1)
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 198)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 198)
    }

    func testFullSelectionIsRecalculatedWhenDepositChanges() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.selectAmountPercentage(1)
        f.presenter.didReceive(existentialDepositResult: .success(200))
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 97)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 97)
    }

    func testPercentageCannotBecomeNegativeWhenCostsExceedBalance() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(balance: 100, fee: 200)
        f.presenter.selectAmountPercentage(1)
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 0)
        XCTAssertFalse(try XCTUnwrap(f.view.amounts.last).isValid)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testFeeRefreshPreservesAbsoluteEditingAmount() throws {
        let f = try PoolJoinConfigContractFixture(amount: 10)
        f.ready()
        let count = f.view.amounts.count
        f.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 300)))
        XCTAssertEqual(f.view.amounts.count, count)
        XCTAssertEqual(f.view.amounts.last?.decimalAmount, 10)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 10)
    }

    func testMissingAccountPublishesZeroBalanceAndBlocksContinuation() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.didReceiveAccountInfo(result: .success(nil))
        let model = try XCTUnwrap(f.view.assets.last)
        XCTAssertEqual(try Decimal(string: XCTUnwrap(model.balance), locale: Locale(identifier: "en")), 0)
        XCTAssertNil(model.price)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testFailedBalanceRefreshCannotReuseOldBalanceForContinuation() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.didReceiveAccountInfo(result: .failure(f.failure))
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        XCTAssertEqual(f.logger.errors.count, 1)
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)))
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
    }

    func testFailedFeeRefreshClearsDisplayedFeeAndBlocksUntilRecovery() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        XCTAssertNotNil(f.view.latestFee)
        f.presenter.didReceiveFee(result: .failure(f.failure))
        XCTAssertNil(f.view.latestFee)
        XCTAssertEqual(f.logger.errors.count, 1)
        let estimates = f.input.estimates
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        XCTAssertEqual(f.input.estimates, estimates + 1)
        f.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
    }

    func testZeroFeeRemainsAValidEstimateAndAllowsExactAmount() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(amount: 99, fee: 0)
        let expected = f.balanceFactory.balanceFromPrice(0, priceData: nil, usageCase: .detailsCrypto)
            .value(for: Locale(identifier: "en"))
        XCTAssertEqual(f.view.latestFee?.amount, expected.amount)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 99)
    }

    func testMissingFeeRequestsOneRetryAndRecoveredFeeAllowsContinuation() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(fee: nil)
        let count = f.input.estimates
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.input.estimates, count + 1)
        XCTAssertTrue(f.router.routes.isEmpty)
        f.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
    }

    func testValidContinuationPreservesWalletAssetViewAndAmount() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(amount: Decimal(1234) / 100)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
        let route = try XCTUnwrap(f.router.routes.last)
        XCTAssertTrue(route.view === f.view)
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertEqual(route.asset.chain.chainId, f.asset.chain.chainId)
        XCTAssertEqual(route.asset.asset.id, f.asset.asset.id)
        XCTAssertEqual(route.amount, Decimal(string: "12.34"))
    }

    func testBelowMinimumBlocksWhileExactMinimumPasses() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(amount: 4)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        XCTAssertFalse(f.validators.presenter.messages.isEmpty)
        f.presenter.updateAmount(5)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 5)
    }

    func testUnavailableMinimumCannotReusePreviousMinimum() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.didReceiveMinBond(nil)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        f.presenter.didReceiveMinBond(500)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
    }

    func testAmountPlusFeeCannotExceedBalance() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(amount: 100)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        f.presenter.updateAmount(98)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 98)
    }

    func testDepositViolationIsBlockingAndCannotBeAcknowledgedIntoAJoin() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(amount: 99)
        f.presenter.didReceive(existentialDepositResult: .success(200))
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        for action in f.validators.presenter.actions {
            action.handler?()
        }
        XCTAssertTrue(f.router.routes.isEmpty)
        f.presenter.updateAmount(98)
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty, "The fee must also leave the required deposit intact")
        f.presenter.updateAmount(97)
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.last?.amount, 97)
    }

    func testFailedDepositRefreshBlocksUntilCurrentDepositArrives() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready()
        f.presenter.didReceive(existentialDepositResult: .failure(f.failure))
        f.presenter.didTapContinueButton()
        XCTAssertTrue(f.router.routes.isEmpty)
        XCTAssertEqual(f.logger.errors.count, 1)
        f.presenter.didReceive(existentialDepositResult: .success(100))
        f.presenter.didTapContinueButton()
        XCTAssertEqual(f.router.routes.count, 1)
    }

    func testLocalizationRefreshReformatsExistingFee() throws {
        let f = try PoolJoinConfigContractFixture()
        f.ready(fee: 123)
        f.locale.selectedLocalization = "de"
        f.presenter.applyLocalization()
        let expected = f.balanceFactory.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "de"))
        XCTAssertEqual(f.view.latestFee?.amount, expected.amount)
    }

    func testLocalizationWithoutFeeKeepsPendingFeeAndDoesNotNavigate() throws {
        let f = try PoolJoinConfigContractFixture()
        f.locale.selectedLocalization = "ja"
        f.presenter.applyLocalization()
        XCTAssertNil(f.view.latestFee)
        XCTAssertTrue(f.router.routes.isEmpty)
        XCTAssertEqual(f.input.estimates, 1)
    }
}

@MainActor
private final class PoolJoinConfigScreenFixture {
    let output = PoolJoinConfigScreenOutput()
    let locale: LocalizationManager
    let controller: StakingPoolJoinConfigViewController
    let models: BalanceViewModelFactory
    var layout: StakingPoolJoinConfigViewLayout {
        controller.rootView
    }

    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let asset = SendPresenterFixture.chainAsset(chainId: "pool-join-config-ui", symbol: "DOT", precision: 2)
        models = BalanceViewModelFactory(
            targetAssetInfo: asset.assetDisplayInfo,
            selectedMetaAccount: PoolCreateContractFixture.wallet("ui", byte: 8)
        )
        controller = StakingPoolJoinConfigViewController(output: output, localizationManager: locale)
        controller.loadViewIfNeeded()
    }

    func amount(_ value: Decimal?) -> IAmountInputViewModel {
        models.createBalanceInputViewModel(value).value(for: Locale(identifier: "en"))
    }
}

private final class PoolJoinConfigScreenOutput: StakingPoolJoinConfigViewOutput {
    var loads = 0
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    var actions: [String] = []
    func didLoad(view _: StakingPoolJoinConfigViewInput) {
        loads += 1
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }

    func updateAmount(_ value: Decimal) {
        amounts.append(value)
    }

    func didTapBackButton() {
        actions.append("back")
    }

    func didTapContinueButton() {
        actions.append("continue")
    }
}

@MainActor
final class PoolJoinConfigScreenContractTests: XCTestCase {
    func testLoadInstallsDelegateAccessoryAndKeepsContinueDisabled() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.layout.amountView.textField.delegate === f.controller)
        XCTAssertNotNil(f.layout.amountView.textField.inputAccessoryView as? AmountInputAccessoryView)
        XCTAssertFalse(f.layout.feeView.actionButton.isEnabled)
    }

    func testButtonsDeliverTheirExactPresenterActionsOnce() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.controller.didReceiveAmountInputViewModel(f.amount(10))
        XCTAssertTrue(f.layout.feeView.actionButton.isEnabled)
        f.layout.feeView.actionButton.sendActions(for: .touchUpInside)
        f.layout.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.actions, ["continue", "back"])
    }

    func testValidThenEmptyBindingUpdatesTextAndDisablesContinue() throws {
        let f = try PoolJoinConfigScreenFixture()
        let valid = f.amount(10)
        f.controller.didReceiveAmountInputViewModel(valid)
        XCTAssertEqual(f.layout.amountView.inputFieldText, valid.displayAmount)
        XCTAssertTrue(f.layout.feeView.actionButton.isEnabled)
        let empty = f.amount(nil)
        f.controller.didReceiveAmountInputViewModel(empty)
        XCTAssertEqual(f.layout.amountView.inputFieldText, empty.displayAmount)
        XCTAssertFalse(f.layout.feeView.actionButton.isEnabled)
    }

    func testReplacingAmountDetachesOldObserverAndRejectsObsoleteCallback() throws {
        let f = try PoolJoinConfigScreenFixture()
        let old = f.amount(10), current = f.amount(20)
        f.controller.didReceiveAmountInputViewModel(old)
        f.controller.didReceiveAmountInputViewModel(current)
        XCTAssertFalse(old.observable.observers.contains { $0.observer === f.controller })
        old.didUpdateAmount(to: 30)
        XCTAssertTrue(f.output.amounts.isEmpty)
        XCTAssertEqual(f.layout.amountView.inputFieldText, current.displayAmount)
        current.didUpdateAmount(to: 25)
        XCTAssertEqual(f.output.amounts, [25])
    }

    func testRebindingSameModelKeepsOneObserverAndOneCallback() throws {
        let f = try PoolJoinConfigScreenFixture()
        let model = f.amount(10)
        f.controller.didReceiveAmountInputViewModel(model)
        f.controller.didReceiveAmountInputViewModel(model)
        XCTAssertEqual(model.observable.observers.filter { $0.observer === f.controller }.count, 1)
        model.didUpdateAmount(to: 11)
        XCTAssertEqual(f.output.amounts, [11])
    }

    func testRealAmountEditUpdatesDisplayAndRechecksValidityImmediately() throws {
        let f = try PoolJoinConfigScreenFixture()
        let model = f.amount(10)
        f.controller.didReceiveAmountInputViewModel(model)
        model.didUpdateAmount(to: 0)
        XCTAssertEqual(f.output.amounts, [0])
        XCTAssertEqual(f.layout.amountView.inputFieldText, model.displayAmount)
        XCTAssertFalse(f.layout.feeView.actionButton.isEnabled)
        model.didUpdateAmount(to: 12)
        XCTAssertEqual(f.output.amounts, [0, 12])
        XCTAssertTrue(f.layout.feeView.actionButton.isEnabled)
    }

    func testTextFieldDelegateUsesRealFormatterAndReportsProcessedAmount() throws {
        let f = try PoolJoinConfigScreenFixture()
        let model = f.amount(1)
        f.controller.didReceiveAmountInputViewModel(model)
        XCTAssertFalse(f.controller.textField(
            f.layout.amountView.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: model.displayAmount.utf16.count),
            replacementString: "25"
        ))
        XCTAssertEqual(model.decimalAmount, 25)
        XCTAssertEqual(f.layout.amountView.inputFieldText, model.displayAmount)
        XCTAssertEqual(f.output.amounts, [25])
    }

    func testEditingWithoutAnAmountModelDoesNotReportOrEnableContinue() throws {
        let f = try PoolJoinConfigScreenFixture()
        XCTAssertFalse(f.controller.textField(
            f.layout.amountView.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "8"
        ))
        XCTAssertTrue(f.output.amounts.isEmpty)
        XCTAssertFalse(f.layout.feeView.actionButton.isEnabled)
    }

    func testAccessoryPercentageAndDoneDeliverOnlyTheChosenFraction() throws {
        let f = try PoolJoinConfigScreenFixture()
        let accessory = try XCTUnwrap(f.layout.amountView.textField.inputAccessoryView as? AmountInputAccessoryView)
        f.controller.didSelect(on: accessory, percentage: 0.5)
        f.controller.didSelectDone(on: accessory)
        XCTAssertEqual(f.output.percentages, [0.5])
        XCTAssertTrue(f.output.amounts.isEmpty)
    }

    func testAccountBindingUpdatesVisibleNameAndProvidesFallbackIcon() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.controller.didReceiveAccountViewModel(AccountViewModel(title: "Join", name: "Alice", icon: nil))
        XCTAssertEqual(f.layout.accountView.subtitle, "Alice")
        XCTAssertNotNil(f.layout.accountView.iconImage)
        f.controller.didReceiveAccountViewModel(AccountViewModel(title: "Join", name: "Bob", icon: nil))
        XCTAssertEqual(f.layout.accountView.subtitle, "Bob")
    }

    func testReceivedLocaleUpdatesAccountAndContinueLabels() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.controller.didReceive(locale: Locale(identifier: "ja"))
        let languages = f.layout.locale.rLanguages
        XCTAssertEqual(f.layout.locale.languageCode, "ja")
        XCTAssertEqual(f.layout.accountView.title, R.string.localizable.poolStakingJoinAccountTitle(preferredLanguages: languages))
        XCTAssertEqual(
            f.layout.feeView.actionButton.imageWithTitleView?.title,
            R.string.localizable.poolStakingJoinButtonTitle(preferredLanguages: languages)
        )
        XCTAssertEqual(f.layout.amountView.locale.languageCode, "ja")
    }

    func testLocalizationManagerRefreshReplacesScreenLocale() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.locale.selectedLocalization = "de"
        f.controller.applyLocalization()
        XCTAssertEqual(f.layout.locale.languageCode, "de")
        XCTAssertEqual(f.layout.feeView.locale.languageCode, "de")
    }

    func testAssetBindingUpdatesSymbolAndPreservesCurrentAmount() throws {
        let f = try PoolJoinConfigScreenFixture()
        let amount = f.amount(12)
        f.controller.didReceiveAmountInputViewModel(amount)
        let model = f.models.createAssetBalanceViewModel(12, balance: 100, priceData: nil)
            .value(for: Locale(identifier: "en"))
        f.controller.didReceiveAssetBalanceViewModel(model)
        XCTAssertEqual(f.layout.amountView.symbol, "DOT")
        let replacement = AssetBalanceViewModel(
            symbol: "ksm",
            balance: "50",
            fiatBalance: nil,
            price: nil,
            iconViewModel: nil,
            selectable: false
        )
        f.controller.didReceiveAssetBalanceViewModel(replacement)
        XCTAssertEqual(f.layout.amountView.symbol, "KSM")
        XCTAssertEqual(f.layout.amountView.inputFieldText, amount.displayAmount)
        XCTAssertTrue(f.layout.feeView.actionButton.isEnabled)
        XCTAssertTrue(f.output.amounts.isEmpty)
    }

    func testFeeBindingShowsActualAmountAndPendingRefreshClearsIt() throws {
        let f = try PoolJoinConfigScreenFixture()
        let model = f.models.balanceFromPrice(Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto)
            .value(for: Locale(identifier: "en"))
        f.controller.didReceiveFeeViewModel(model)
        let feeView = try XCTUnwrap(f.layout.feeView.networkFeeView)
        XCTAssertEqual(feeView.tokenLabel.text, model.amount)
        XCTAssertFalse(feeView.activityIndicator.isAnimating)
        f.controller.didReceiveFeeViewModel(nil)
        XCTAssertNil(feeView.tokenLabel.text)
        XCTAssertTrue(feeView.activityIndicator.isAnimating)
    }

    func testFeeRecoveryReusesFooterAndStopsPendingIndicator() throws {
        let f = try PoolJoinConfigScreenFixture()
        f.controller.didReceiveFeeViewModel(nil)
        let feeView = try XCTUnwrap(f.layout.feeView.networkFeeView)
        XCTAssertTrue(feeView.activityIndicator.isAnimating)
        let model = f.models.balanceFromPrice(2, priceData: nil, usageCase: .detailsCrypto)
            .value(for: Locale(identifier: "en"))
        f.controller.didReceiveFeeViewModel(model)
        XCTAssertTrue(f.layout.feeView.networkFeeView === feeView)
        XCTAssertFalse(feeView.activityIndicator.isAnimating)
        XCTAssertEqual(feeView.tokenLabel.text, model.amount)
    }

    func testContentStaysAboveActionFooterAcrossPhoneWidths() throws {
        let f = try PoolJoinConfigScreenFixture()
        for width: CGFloat in [320, 430] {
            f.layout.frame = CGRect(x: 0, y: 0, width: width, height: 844)
            f.layout.setNeedsLayout()
            f.layout.layoutIfNeeded()
            XCTAssertGreaterThan(f.layout.feeView.frame.height, 0)
            XCTAssertLessThanOrEqual(f.layout.contentView.frame.maxY, f.layout.feeView.frame.minY)
            XCTAssertGreaterThan(f.layout.amountView.frame.width, 0)
            XCTAssertLessThanOrEqual(f.layout.amountView.frame.width, width)
            XCTAssertEqual(f.layout.amountView.frame.height, 92, accuracy: 0.5)
        }
    }
}
