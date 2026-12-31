import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

struct SendPresenterFixture {
    let presenter: SendPresenter
    let interactor: SendPresenterInteractor
    let router = SendPresenterRouter()
    let view = SendPresenterView()
    let asset: ChainAsset

    init(asset: ChainAsset? = nil, feeAsset: ChainAsset? = nil) throws {
        self.asset = asset ?? Self.chainAsset(chainId: "relay-a", symbol: "AAA", precision: 2)
        let wallet = AccountGenerator.generateMetaAccount()
        let settings = SelectedWalletSettings(storageFacade: UserDataStorageTestFacade(), operationQueue: OperationQueue())
        settings.applySetupResult(.success(wallet), when: { true })
        interactor = SendPresenterInteractor(wallet: wallet)
        interactor.feeAsset = feeAsset
        let validator = SendDataValidatingFactory(presentable: router)
        validator.view = view
        presenter = SendPresenter(
            interactor: interactor, router: router,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            viewModelFactory: SendPresenterModelFactory(), dataValidatingFactory: validator,
            wallet: wallet, initialData: .chainAsset(self.asset), selectedWalletSettings: settings
        )
        presenter.didLoad(view: view)
    }

    static func chainAsset(
        chainId: String,
        symbol: String,
        precision: UInt16,
        assetId: String = "0",
        utility: Bool = true
    ) -> ChainAsset {
        let asset = AssetModel(
            id: assetId, name: symbol, symbol: symbol, precision: precision, icon: nil,
            currencyId: nil, existentialDeposit: nil, color: nil, isUtility: utility, isNative: utility,
            staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil,
            coingeckoPriceId: nil
        )
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: chainId, paraId: nil, name: chainId,
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    func loadBalance(_ amount: BigUInt, for chainAsset: ChainAsset? = nil) {
        presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: amount)),
            for: chainAsset ?? asset
        )
        presenter.didReceiveAssetAccountInfo(assetAccountInfo: nil)
    }
}

final class SendPresenterInteractor: SendInteractorInput {
    func defineAvailableChains(for chainAsset: ChainAsset, wallet: fearless.MetaAccountModel, completionBlock: @escaping ([ChainModel]?) -> Void) {
        defineAvailableChains(for: chainAsset.asset, wallet: wallet, completionBlock: completionBlock)
    }

    func invalidateScamInfo() {}

    let dependencyContainer: SendDepencyContainer
    weak var output: SendInteractorOutput?
    var subscriptions: [ChainAsset] = []
    var feeAsset: ChainAsset?
    var validationInputs: [String?] = []
    var estimates: [(amount: BigUInt, tip: BigUInt?)] = []
    var memos: [String?] = []
    var scamAddresses: [String] = []
    var availableChains: [ChainModel]?
    var availableChainsCompletion: (([ChainModel]?) -> Void)?
    var setupHandler: ((SendInteractorOutput) -> Void)?
    var addressResult: AddressValidationResult?

    init(wallet: MetaAccountModel) {
        dependencyContainer = SendDepencyContainer(
            wallet: wallet,
            operationManager: OperationManagerFacade.sharedManager
        )
    }

    func setup(with output: SendInteractorOutput) {
        self.output = output
        setupHandler?(output)
    }

    func updateSubscriptions(for chainAsset: ChainAsset) {
        subscriptions.append(chainAsset)
    }

    func defineAvailableChains(
        for _: AssetModel,
        wallet _: MetaAccountModel,
        completionBlock: @escaping ([ChainModel]?) -> Void
    ) {
        availableChainsCompletion = completionBlock
        completionBlock(availableChains)
    }

    func estimateFee(for amount: BigUInt, tip: BigUInt?, for _: String?, memo: String?, chainAsset _: ChainAsset) {
        estimates.append((amount, tip))
        memos.append(memo)
    }

    func validate(address: String?, for _: ChainModel) -> AddressValidationResult {
        validationInputs.append(address)
        if let addressResult {
            return addressResult
        }
        guard let address, !address.isEmpty else { return .invalid(nil) }
        return .valid(address)
    }

    func fetchScamInfo(for address: String, chain _: ChainModel) {
        scamAddresses.append(address)
    }

    func getFeePaymentChainAsset(for chainAsset: ChainAsset?) -> ChainAsset? {
        feeAsset ?? chainAsset
    }

    func getPossibleChains(for _: String) async -> [ChainModel]? {
        availableChains
    }

    func calculateEquilibriumBalance(chainAsset _: ChainAsset, amount _: Decimal) {}
    func didReceive(xorlessTransfer _: XorlessTransfer) {}
    func convert(
        chainAsset _: ChainAsset,
        toChainAsset _: ChainAsset,
        amount _: BigUInt
    ) async throws -> SwapValues? {
        nil
    }

    func provideConstants(for _: ChainAsset) {}
}
