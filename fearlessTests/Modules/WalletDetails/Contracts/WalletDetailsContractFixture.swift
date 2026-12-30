import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class WalletDetailsContractFixture {
    let interactor = WalletDetailsInputProbe()
    let router = WalletDetailsRouteProbe()
    let view = WalletDetailsViewProbe()
    let factory = WalletDetailsFactoryProbe()
    let presenter: WalletDetailsPresenter

    init(flow: WalletDetailsFlow? = nil) throws {
        presenter = WalletDetailsPresenter(
            interactor: interactor, wireframe: router, viewModelFactory: factory,
            flow: flow ?? .normal(wallet: Self.wallet()),
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.didLoad(ui: view)
    }

    static func wallet(
        id: String = "synthetic-details-first",
        account: Bool = true,
        unused: [String]? = nil,
        accounts: Set<ChainAccountModel> = []
    ) -> MetaAccountModel {
        let key = account ? Data(repeating: 0x71, count: 32) : nil
        return MetaAccountModel(
            metaId: id, name: id, substrateAccountId: key, substrateCryptoType: 0, substratePublicKey: key,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: accounts, assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: unused, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func chain(
        id: String = "synthetic-details-chain", name: String = "Synthetic Chain",
        explorers: [ChainModel.ExternalApiExplorer]? = nil
    ) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: id, paraId: nil, name: name, xcm: nil,
            nodes: [], addressPrefix: 42, icon: nil,
            externalApi: explorers.map { ChainModel.ExternalApiSet(explorers: $0) },
            iosMinAppVersion: nil, identityChain: nil
        )
    }

    static func account(chain: ChainModel? = nil, wallet: MetaAccountModel? = nil) throws -> ChainAccountInfo {
        let selectedChain = chain ?? Self.chain()
        let selectedWallet = wallet ?? Self.wallet()
        return ChainAccountInfo(
            chain: selectedChain,
            account: try XCTUnwrap(selectedWallet.fetch(for: selectedChain.accountRequest()))
        )
    }

    func showMenu(_ account: ChainAccountInfo? = nil, options: [ExportOption] = [.keystore]) throws {
        presenter.didReceiveExportOptions(options: options, for: try account ?? Self.account())
        XCTAssertEqual(router.menus.count, 1)
    }

    func choose(_ action: String, menu: Int = 0) throws {
        let value = router.menus[menu]
        let index = try XCTUnwrap(value.items.firstIndex { Self.actionName($0) == action })
        value.callback(index)
    }

    static func actionName(_ action: ChainAction) -> String {
        switch action {
        case .copyAddress: return "copy"
        case .switchNode: return "node"
        case .export: return "export"
        case .replace: return "replace"
        case .useStoredAccount: return "stored"
        case .useWalletAccount: return "wallet"
        case .wrappedBitcoin: return "wrappedBitcoin"
        case .switchToPasswordAccount: return "password"
        case .subscan: return "subscan"
        case .polkascan: return "polkascan"
        case .etherscan: return "etherscan"
        case .reefscan: return "reef"
        case .oklink: return "oklink"
        case .claimCrowdloanRewards: return "crowdloan"
        }
    }
}

final class WalletDetailsInputProbe: WalletDetailsInteractorInputProtocol {
    func selectChainAccount(_: ChainAccountSelection, chain _: ChainModel) {}
    func setWrappedBitcoin(_: Bool, chain _: ChainModel) {}
    func switchToPasswordAccount(_: UniversalWalletNoPasswordAccount) {}

    var setups = 0
    var exportRequests: [ChainAccountInfo] = []
    var unused: [ChainModel] = []
    func setup() { setups += 1 }
    func getAvailableExportOptions(for chainAccount: ChainAccountInfo) { exportRequests.append(chainAccount) }
    func markUnused(chain: ChainModel) { unused.append(chain) }
}

final class WalletDetailsViewProbe: UIViewController, WalletDetailsViewProtocol {
    var states: [WalletDetailsViewState] = []
    var locales: [Locale] = []
    func didReceive(state: WalletDetailsViewState) { states.append(state) }
    func didReceive(locale: Locale) { locales.append(locale) }
}

final class WalletDetailsFactoryProbe: WalletDetailsViewModelFactoryProtocol {
    func buildNormalViewModel(flow: WalletDetailsFlow, chains: [ChainModel], chainsWithStoredAccounts _: [ChainModel], locale: Locale, searchText: String?) -> WalletDetailsViewModel {
        buildNormalViewModel(flow: flow, chains: chains, locale: locale, searchText: searchText)
    }

    struct Request {
        let flow: WalletDetailsFlow
        let chains: [ChainModel]
        let locale: Locale
        let search: String?
        let exporting: Bool
    }

    var requests: [Request] = []

    func buildNormalViewModel(
        flow: WalletDetailsFlow,
        chains: [ChainModel],
        locale: Locale,
        searchText: String?
    ) -> WalletDetailsViewModel {
        requests.append(Request(flow: flow, chains: chains, locale: locale, search: searchText, exporting: false))
        return WalletDetailsViewModel(navigationTitle: "normal", walletName: flow.wallet.name, sections: [])
    }

    func buildExportViewModel(
        flow: WalletDetailsFlow,
        chains: [ChainModel],
        locale: Locale,
        searchText: String?
    ) -> WalletExportViewModel {
        requests.append(Request(flow: flow, chains: chains, locale: locale, search: searchText, exporting: true))
        return WalletExportViewModel(navigationTitle: "export", walletName: flow.wallet.name, sections: [])
    }
}
