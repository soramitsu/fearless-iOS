@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@MainActor
enum RewardPayoutContractData {
    static func wallet() -> fearless.MetaAccountModel {
        let key = Data(repeating: 0x71, count: 32)
        return fearless.MetaAccountModel(
            metaId: "synthetic-payout-" + UUID().uuidString,
            name: "Payout test",
            substrateAccountId: key,
            substrateCryptoType: 0,
            substratePublicKey: key,
            ethereumAddress: nil,
            ethereumPublicKey: nil,
            chainAccounts: [],
            assetKeysOrder: nil,
            canExportEthereumMnemonic: false,
            unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil,
            assetsVisibility: [],
            hasBackup: false,
            favouriteChainIds: []
        )
    }

    static func asset() -> ChainAsset {
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "synthetic-payout-" + UUID().uuidString,
            paraId: nil,
            name: "Synthetic relay",
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            externalApi: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        let asset = AssetModel(
            id: "0",
            name: "DOT",
            symbol: "DOT",
            precision: 10,
            icon: nil,
            price: nil,
            fiatDayChange: nil,
            currencyId: "0",
            existentialDeposit: nil,
            color: nil,
            isUtility: true,
            isNative: true,
            staking: nil,
            purchaseProviders: nil,
            type: nil,
            ethereumType: nil,
            priceProvider: nil,
            coingeckoPriceId: nil
        )
        chain.assets.insert(asset)
        return ChainAsset(chain: chain, asset: asset)
    }

    static func payout(era: EraIndex = 10, reward: Decimal = Decimal(string: "1.25")!, name: String? = "Validator A", byte: UInt8 = 0x72) -> PayoutInfo {
        PayoutInfo(
            era: era,
            validator: Data(repeating: byte, count: 32),
            reward: reward,
            identity: name.map { AccountIdentity(name: $0) },
            page: nil
        )
    }

    static func info(_ payouts: [PayoutInfo], active: EraIndex = 10, depth: UInt32 = 4) -> PayoutsInfo {
        PayoutsInfo(activeEra: active, historyDepth: depth, payouts: payouts)
    }

    static func countdown(sessionLength: SessionIndex = 10) -> EraCountdown {
        EraCountdown(
            activeEra: 10,
            currentEra: 10,
            eraLength: 2,
            sessionLength: sessionLength,
            activeEraStartSessionIndex: 0,
            currentSessionIndex: 0,
            currentSlot: 0,
            genesisSlot: 0,
            blockCreationTime: 1000,
            createdAtDate: Date()
        )
    }
}

@MainActor
final class RewardPayoutContractFixture {
    let asset = RewardPayoutContractData.asset()
    let wallet = RewardPayoutContractData.wallet()
    let input = RewardPayoutInputProbe()
    let route = RewardPayoutRouteProbe()
    let view = RewardPayoutViewProbe()
    let time = RewardPayoutTimeProbe()
    let factory: StakingPayoutViewModelFactory
    let presenter: StakingRewardPayoutsPresenter
    init() {
        factory = StakingPayoutViewModelFactory(
            chain: asset.chain,
            balanceViewModelFactory: BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet),
            timeFormatter: time
        )
        presenter = StakingRewardPayoutsPresenter(chainAsset: asset, wallet: wallet, viewModelFactory: factory)
        presenter.view = view
        presenter.interactor = input
        presenter.wireframe = route
    }
}

final class RewardPayoutTimeProbe: TimeFormatterProtocol {
    var values: [TimeInterval] = []
    var fails = false
    func string(from timeInterval: TimeInterval) throws -> String {
        values.append(timeInterval)
        if fails {
            throw NSError(domain: "SyntheticTimeFormatting", code: 1)
        }
        return "countdown"
    }
}

final class RewardPayoutInputProbe: StakingRewardPayoutsInteractorInputProtocol {
    var setups = 0
    var reloads = 0
    func setup() {
        setups += 1
    }

    func reload() {
        reloads += 1
    }
}

final class RewardPayoutViewProbe: UIViewController, StakingRewardPayoutsViewProtocol {
    var states: [StakingRewardPayoutsViewState] = []
    func reload(with state: StakingRewardPayoutsViewState) {
        states.append(state)
    }

    func applyLocalization() {}
}

final class RewardPayoutRouteProbe: StakingRewardPayoutsWireframeProtocol {
    struct Detail {
        let owner: ControllerBackedProtocol?
        let payout: PayoutInfo
        let activeEra: EraIndex
        let depth: UInt32
        let asset: ChainAsset
        let wallet: fearless.MetaAccountModel
    }

    struct Confirmation {
        let payouts: [PayoutInfo]
        let asset: ChainAsset
        let wallet: fearless.MetaAccountModel
        let owner: ControllerBackedProtocol?
    }

    var details: [Detail] = []
    var confirmations: [Confirmation] = []
    func showRewardDetails(from view: ControllerBackedProtocol?, payoutInfo: PayoutInfo, activeEra: EraIndex, historyDepth: UInt32, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        details.append(Detail(owner: view, payout: payoutInfo, activeEra: activeEra, depth: historyDepth, asset: chainAsset, wallet: wallet))
    }

    func showPayoutConfirmation(for payouts: [PayoutInfo], chainAsset: ChainAsset, wallet: fearless.MetaAccountModel, from view: ControllerBackedProtocol?) {
        confirmations.append(Confirmation(payouts: payouts, asset: chainAsset, wallet: wallet, owner: view))
    }
}
