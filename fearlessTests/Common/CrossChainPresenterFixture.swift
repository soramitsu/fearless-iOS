import BigInt
import SoraFoundation
import SSFModels
import SSFExtrinsicKit
import SSFUtils
import SSFXCM
import XCTest
@testable import fearless

struct CrossChainPresenterFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let interactor = CrossChainPresenterProbe()
    let router = CrossChainRouterProbe()
    let view = CrossChainPresenterViewProbe()
    let picker = CrossChainPickerProbe()
    let origin: ChainAsset
    let native: ChainAsset
    let destination: ChainModel
    let route: ReviewedCrossChainRouteContext
    let accountId: Data
    let recipient: String
    let presenter: CrossChainPresenter

    init(gate: CrossChainValidationGate? = nil) throws {
        let chains = try CrossChainReviewedRouteTests.registryChains()
        let definition = try XCTUnwrap(ReviewedXcmRouteRegistry.routes.first {
            $0.originSymbol == "LLM" && $0.originChainId == ReviewedXcmRouteRegistry.liberlandChainId
        })
        let chain = try XCTUnwrap(chains.first { $0.chainId == definition.originChainId })
        origin = try ChainAsset(chain: chain, asset: XCTUnwrap(chain.assets.first { $0.id == definition.originAssetId }))
        native = try XCTUnwrap(chain.utilityChainAssets().first)
        destination = try XCTUnwrap(chains.first { $0.chainId == definition.execution.destinationChainId })
        route = ReviewedCrossChainRouteContext(definition: definition, providerId: ReviewedXcmRouteRegistry.providerId(for: definition))
        let account = try XCTUnwrap(wallet.fetch(for: chain.accountRequest())); accountId = account.accountId
        recipient = try AddressFactory.address(
            for: RewardEngineFixture.second,
            chainFormat: destination.chainFormat
        )
        let services = XcmAssembly.createReadOnlyServices(
            chainId: chain.chainId, cryptoType: account.cryptoType, chainMetadata: nil,
            accountId: account.accountId, chainType: chain.chainBaseType,
            sourceConfig: ApplicationConfig.shared,
            chainRegistry: ChainRegistryFacade.sharedRegistry
        )
        interactor.deps = CrossChainDepsContainer.CrossChainConfirmationDeps(
            xcmServices: services, destinationExistentialDepositService: nil,
            destinationStorageRequestPerformer: nil
        )
        let validating = gate ?? SendDataValidatingFactory(presentable: router)
        validating.basePresentable = router; validating.view = view
        presenter = CrossChainPresenter(
            originChainAsset: origin,
            reviewedRoute: route,
            wallet: wallet,
            viewModelFactory: CrossChainModelProbe(),
            dataValidatingFactory: validating,
            logger: Logger.shared,
            interactor: interactor,
            router: router,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.didLoad(view: view)
    }

    func chooseDestination() {
        presenter.chainSelection(view: picker, didCompleteWith: destination, contextTag: nil)
    }

    func balance(_ amount: Decimal, asset: ChainAsset? = nil, accountId: Data? = nil) throws {
        let selected = asset ?? origin
        let raw = try XCTUnwrap(amount.toSubstrateAmount(precision: Int16(selected.asset.precision)))
        presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: raw)),
            accountId: accountId ?? self.accountId,
            chainAsset: selected
        )
    }

    func originFee(_ amount: Decimal) throws {
        let raw = try XCTUnwrap(amount.toSubstrateAmount(precision: Int16(native.asset.precision)))
        presenter.didReceiveOriginFee(result: .success(raw))
    }

    func destinationFee(_ amount: Decimal?) throws {
        if let amount {
            presenter.didReceiveDestinationFee(result: .success(amount))
        } else {
            presenter.didReceiveDestinationFee(result: .failure(ReviewedCrossChainSubmissionError.destinationFeeUnavailable))
        }
    }

    func ready(amount: Decimal = 2) throws {
        chooseDestination()
        try balance(100, asset: native); try balance(100)
        presenter.didReceiveExistentialDeposit(result: .success(0))
        presenter.didReceiveDestinationExistentialDeposit(result: .success(0))
        presenter.didReceiveAssetAccountInfo(assetAccountInfo: nil)
        presenter.searchTextDidChanged(recipient)
        presenter.didReceiveDestinationAccountInfo(accountInfo: AccountInfo(ethBalance: 1))
        update(amount)
        try originFee(0.1); try destinationFee(0.2)
    }

    func update(_ amount: Decimal) {
        view.amount?.didUpdateAmount(to: amount)
        presenter.updateAmount(amount)
    }

    func foreignAsset() -> ChainAsset {
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "foreign-chain",
            paraId: nil,
            name: "Foreign",
            assets: [origin.asset],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: origin.asset)
    }

    func accountWithoutSubstrate() -> MetaAccountModel {
        MetaAccountModel(
            metaId: "missing-substrate",
            name: "EVM only",
            substrateAccountId: nil,
            substrateCryptoType: 0,
            substratePublicKey: nil,
            ethereumAddress: wallet.ethereumAddress,
            ethereumPublicKey: wallet.ethereumPublicKey,
            chainAccounts: [],
            assetKeysOrder: nil,
            canExportEthereumMnemonic: true,
            unusedChainIds: nil,
            selectedCurrency: wallet.selectedCurrency,
            networkManagmentFilter: nil,
            assetsVisibility: [],
            hasBackup: true,
            favouriteChainIds: []
        )
    }
}
