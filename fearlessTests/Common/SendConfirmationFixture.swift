import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

struct SendConfirmationFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset: ChainAsset
    let presenter: WalletSendConfirmPresenter
    let interactor: SendConfirmationInteractorProbe
    let router = SendConfirmationRouterProbe()
    let view = SendConfirmationViewProbe()

    init(
        asset: ChainAsset? = nil,
        amount: BigUInt = 125,
        tip: BigUInt? = nil,
        feeViewModel: BalanceViewModelProtocol? = nil,
        xorless: Bool = false,
        startsImmediately: Bool = true,
        authorizer: SubmissionAuthorizing = CovDSubmissionAuthorizerStub()
    ) throws {
        self.asset = asset ?? SendPresenterFixture.chainAsset(chainId: "relay", symbol: "TOK", precision: 2)
        interactor = SendConfirmationInteractorProbe(wallet: wallet)
        let validator = SendDataValidatingFactory(presentable: router)
        validator.view = view
        presenter = WalletSendConfirmPresenter(
            interactor: interactor, wireframe: router,
            accountViewModelFactory: SendConfirmationAccountFactory(),
            dataValidatingFactory: validator,
            walletSendConfirmViewModelFactory: WalletSendConfirmViewModelFactory(
                amountFormatterFactory: AssetBalanceFormatterFactory(),
                assetInfo: self.asset.asset.displayInfo
            ), logger: nil, chainAsset: self.asset, wallet: wallet,
            call: xorless ? .xorlessTransfer(XorlessTransfer(
                dexId: "0", assetId: SoraAssetId(wrappedValue: "asset"), receiver: Data(
                    repeating: 1,
                    count: 32
                ),
                amount: amount, desiredXorAmount: 1, maxAmountIn: 1, selectedSourceTypes: [],
                filterMode: PolkaswapCallFilterModeType(wrappedName: "Disabled", wrappedValue: nil),
                additionalData: Data("recipient".utf8)
            )) : .transfer(Transfer(
                chainAsset: self.asset,
                amount: amount,
                receiver: "recipient",
                tip: tip,
                appId: nil
            )),
            scamInfo: nil, feeViewModel: feeViewModel,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            submissionAuthorizer: authorizer
        )
        presenter.view = view
        if startsImmediately {
            presenter.setup()
        }
    }

    func ready(balance: BigUInt = 1000, fee: BigUInt = 100) {
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: balance)), for: asset)
        presenter.didReceiveMinimumBalance(result: .success(1))
        presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee)))
    }

    static func mixedAssetWithPrices() -> ChainAsset {
        let prefix = UUID().uuidString
        let token = AssetModel(
            id: "1",
            name: "Token",
            symbol: "TOKEN",
            precision: 2,
            isUtility: false,
            isNative: false,
            coingeckoPriceId: prefix + "token"
        )
        let native = AssetModel(
            id: "0",
            name: "Native",
            symbol: "NAT",
            precision: 4,
            isUtility: true,
            isNative: true,
            coingeckoPriceId: prefix + "native"
        )
        let currency = Currency.defaultCurrency()
        seedPrices(prefix: prefix, currency: currency)
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "mixed",
            paraId: nil,
            name: "Mixed",
            assets: [token, native],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: token)
    }

    private static func seedPrices(prefix: String, currency: Currency) {
        ExactAssetPriceCache.shared.upsert([
            PriceData(
                currencyId: currency.id,
                priceId: prefix + "token",
                price: "9",
                fiatDayChange: nil,
                coingeckoPriceId: nil
            ),
            PriceData(
                currencyId: currency.id,
                priceId: prefix + "native",
                price: "2",
                fiatDayChange: nil,
                coingeckoPriceId: nil
            )
        ])
    }

    static func mixedAsset() -> ChainAsset {
        let token = SendPresenterFixture.chainAsset(
            chainId: "mixed",
            symbol: "TOKEN",
            precision: 2,
            assetId: "1",
            utility: false
        ).asset
        let native = SendPresenterFixture.chainAsset(chainId: "mixed", symbol: "NAT", precision: 4).asset
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "mixed",
            paraId: nil,
            name: "Mixed",
            assets: [token, native],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: token)
    }
}

final class SendConfirmationInteractorProbe: WalletSendConfirmInteractorInputProtocol {
    func retryUnresolvedTransfer(hash _: String) {}
    func allowReplacingUnresolvedTransfer(hash _: String, completion: @escaping (Bool) -> Void) { completion(false) }

    let dependencyContainer: SendDepencyContainer
    var setups = 0
    var setupHandler: (() -> Void)?
    var submissions = 0
    var refreshedFees = 0
    var equilibriumAmounts: [Decimal] = []
    var acknowledgedHashes: [String] = []
    var constants = 0
    var holdsFeeAcknowledgement = false
    var feePresentations: [BigUInt] = []
    var feeCompletions: [(Bool) -> Void] = []
    var onFeePresentation: (() -> Void)?
    init(wallet: MetaAccountModel) {
        dependencyContainer = SendDepencyContainer(
            wallet: wallet,
            operationManager: OperationManagerFacade.sharedManager
        )
    }

    func setup() {
        setups += 1
        let handler = setupHandler
        setupHandler = nil
        handler?()
    }

    func submitExtrinsic() {
        submissions += 1
    }

    func getFeePaymentChainAsset(for chainAsset: ChainAsset?) -> ChainAsset? {
        WalletSendConfirmInteractor.resolveFeePaymentChainAsset(for: chainAsset)
    }

    func fetchEquilibriumTotalBalance(chainAsset _: ChainAsset, amount: Decimal) {
        equilibriumAmounts.append(amount)
    }

    func provideConstants() {
        constants += 1
    }

    func confirmFeePresentation(fee: BigUInt, completion: @escaping (Bool) -> Void) {
        feePresentations.append(fee)
        feeCompletions.append(completion)
        onFeePresentation?()
        if !holdsFeeAcknowledgement {
            completion(true)
        }
    }

    func acknowledgeSubmittedTransfer(
        hash: String,
        recoveredIdentity _: TonTransferIntentIdentity?,
        completion: @escaping (Bool) -> Void
    ) {
        acknowledgedHashes.append(hash)
        completion(true)
    }

    func refreshFee() {
        refreshedFees += 1
    }
}

final class SendConfirmationAccountFactory: AccountViewModelFactoryProtocol {
    func buildViewModel(title: String, address: String, locale _: Locale) -> AccountViewModel {
        AccountViewModel(title: title, name: address, icon: nil)
    }

    func buildViewModel(title: String, address: String, name: String?, locale _: Locale) -> AccountViewModel {
        AccountViewModel(title: title, name: name ?? address, icon: nil)
    }
}

final class SendConfirmationViewProbe: UIViewController, WalletSendConfirmViewProtocol, Localizable {
    var models: [WalletSendConfirmViewModel] = []
    var loading: [Bool] = []
    var starts = 0
    var stops = 0
    var onModel: (() -> Void)?
    func didReceive(state: WalletSendConfirmViewState) {
        if case let .loaded(model) = state {
            models.append(model); onModel?()
        }
    }

    func didReceive(isLoading: Bool) {
        loading.append(isLoading)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }

    func applyLocalization() {}
}

final class SendConfirmationRouterProbe: WalletSendConfirmWireframeProtocol {
    var closed = 0
    var finished = 0
    var successHashes: [String] = []
    var alerts: [SheetAlertPresentableViewModel] = []
    var errors: [Error] = []
    var fallbackErrors = 0
    var handlesErrors = false
    func close(view _: ControllerBackedProtocol?) {
        closed += 1
    }

    func finish(view _: ControllerBackedProtocol?) {
        finished += 1
    }

    func complete(on _: ControllerBackedProtocol?, title: String, chainAsset _: ChainAsset) {
        successHashes.append(title)
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return handlesErrors
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) {
        fallbackErrors += 1
    }
}
