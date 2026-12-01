import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ChainAccountContractFixture {
    var asset: ChainAsset { interactor.chainAsset }
    let wallet = AccountGenerator.generateMetaAccount()
    let interactor: ChainAccountContractInteractor
    let router = ChainAccountContractRouter()
    let view = ChainAccountContractView()
    let module = ChainAccountContractModule()
    let balanceModule = ChainAccountContractBalanceModule()
    let logger = EraPagingLogger()
    let presenter: ChainAccountPresenter

    init(mode: ChainAccountViewMode = .extended, asset: ChainAsset? = nil) throws {
        interactor = ChainAccountContractInteractor(asset: asset ?? Self.asset())
        presenter = ChainAccountPresenter(
            interactor: interactor, wireframe: router,
            viewModelFactory: ChainAccountViewModelFactory(
                assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
            ),
            logger: logger, wallet: wallet, moduleOutput: module, balanceInfoModule: balanceModule,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            balanceViewModelFactory: StubBalanceViewModelFactory(), mode: mode
        )
        presenter.view = view
    }

    static func asset(chain: String = "chain-account", id: String = "0", precision: UInt16 = 2) -> ChainAsset {
        SendPresenterFixture.chainAsset(chainId: chain, symbol: "TOK", precision: precision, assetId: id)
    }

    func accountId(_ wallet: MetaAccountModel? = nil, asset: ChainAsset? = nil) throws -> Data {
        try XCTUnwrap((wallet ?? self.wallet).fetch(for: (asset ?? self.asset).chain.accountRequest())?.accountId)
    }

    func balances(accountInfos: [ChainAssetKey: AccountInfo?] = [:]) -> WalletBalanceInfo {
        WalletBalanceInfo(
            totalFiatValue: 0,
            enabledAssetFiatBalance: 0,
            dayChangePercent: 0,
            dayChangeValue: 0,
            totalDayChangePercent: 0, totalDayChangeValue: 0, currency: wallet.selectedCurrency,
            prices: [],
            accountInfos: accountInfos, exclusions: PortfolioExclusions()
        )
    }

    func ready(raw: BigUInt = 10000, frozen: Decimal? = 20, locked: Decimal? = 3) async throws {
        presenter.didReceiveWalletBalancesResult(.success([wallet.metaId: balances()]))
        presenter.didReceiveBalanceLocks(locked)
        presenter.didReceiveAssetFrozen(frozen)
        presenter.didReceive(accountInfo: AccountInfo(ethBalance: raw), for: asset, accountId: try accountId())
        await flush()
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func amounts() -> (free: String?, locked: String?) {
        let model = view.balances.last ?? nil
        let locale = Locale(identifier: "en_US")
        return (model?.transferrableValue.value(for: locale).amount, model?.lockedValue.value(for: locale).amount)
    }
}

final class ChainAccountContractInteractor: ChainAccountInteractorInputProtocol {
    var chainAsset: ChainAsset
    var availableChainAssets: [ChainAsset] = []
    var setups = 0
    var updates = 0
    var addresses: [String] = []
    var chains: [ChainModel] = []
    var claimAvailable = false
    var onSetup: (() -> Void)?
    init(asset: ChainAsset) { chainAsset = asset }
    func setup() { setups += 1; onSetup?() }
    func getAvailableExportOptions(for address: String) { addresses.append(address) }
    func update(chain: ChainModel) { chains.append(chain) }
    func updateData() { updates += 1 }
    func checkIsClaimAvailable() -> Bool { claimAvailable }
}

final class ChainAccountContractModule: ChainAccountModuleOutput {
    var history: [ChainAsset?] = []
    func updateTransactionHistory(for chainAsset: ChainAsset?) { history.append(chainAsset) }
}

final class ChainAccountContractBalanceModule: BalanceInfoModuleInput {
    var replacements: [BalanceInfoType] = []
    func replace(infoType: BalanceInfoType) { replacements.append(infoType) }
}

final class ChainAccountContractView: UIViewController, ChainAccountViewProtocol {
    var states: [ChainAccountViewState] = []
    var balances: [ChainAccountBalanceViewModel?] = []
    var contentView: UIView { view }
    var contentInsets = UIEdgeInsets.zero
    var preferredContentHeight: CGFloat { 0 }
    let observable = ViewModelObserverContainer<ContainableObserver>()
    func setContentInsets(_ contentInsets: UIEdgeInsets, animated _: Bool) { self.contentInsets = contentInsets }
    func didReceiveState(_ state: ChainAccountViewState) { states.append(state) }
    func didReceive(balanceViewModel: ChainAccountBalanceViewModel?) { balances.append(balanceViewModel) }
    var lastModel: ChainAccountViewModel? {
        guard let state = states.last, case let .loaded(model) = state else { return nil }
        return model
    }
}
