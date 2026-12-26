import BigInt
import Foundation
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RewardDestSetupFixture {
    let asset: ChainAsset
    let wallet = RewardDestSetupFixture.wallet(seed: 1)
    let otherWallet = RewardDestSetupFixture.wallet(seed: 2)
    let view = RewardDestSetupView()
    let router = RewardDestSetupRouter()
    let input = RewardDestSetupInput()
    let validation = StakingValidatorFixture()
    let engine = RewardEngineFixture.portion()
    let logger = HistoryInteractorLogger()
    let models: RewardDestSetupModels
    let presenter: StakingRewardDestSetupPresenter
    let failure = NSError(domain: "reward-destination-contract", code: 71)

    init(validationFactory: StakingDataValidatingFactoryProtocol? = nil, sora: Bool = false) {
        asset = StakingMainFixture.makeAsset(chainId: "reward-destination", name: sora ? "Sora Mainnet" : "Relay")
        let balance = BalanceViewModelFactory(
            targetAssetInfo: asset.asset.displayInfo,
            selectedMetaAccount: wallet
        )
        models = RewardDestSetupModels(real: ChangeRewardDestinationViewModelFactory(
            rewardDestinationViewModelFactory: RewardDestinationViewModelFactory(
                balanceViewModelFactory: balance, iconGenerator: UniversalIconGenerator(), chainAsset: asset
            )
        ))
        presenter = StakingRewardDestSetupPresenter(
            wireframe: router, interactor: input, rewardDestViewModelFactory: models,
            balanceViewModelFactory: balance, dataValidatingFactory: validationFactory ?? validation.factory,
            applicationConfig: ApplicationConfig.shared, chain: asset.chain, asset: asset.asset,
            selectedAccount: wallet, rewardChainAsset: nil, logger: logger
        )
        presenter.view = view
    }

    static func wallet(seed: UInt8, hasAccount: Bool = true) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: "reward-wallet-\(seed)", name: "Wallet \(seed)",
            substrateAccountId: hasAccount ? Data(repeating: seed, count: 32) : nil,
            substrateCryptoType: 0, substratePublicKey: hasAccount ? Data(repeating: seed, count: 32) : nil,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }

    func account(_ wallet: fearless.MetaAccountModel? = nil) throws -> fearless.ChainAccountResponse {
        try XCTUnwrap((wallet ?? self.wallet).fetch(for: asset.chain.accountRequest()))
    }

    func stash() throws -> StashItem {
        StashItem(
            stash: try XCTUnwrap(account().toAddress()),
            controller: try XCTUnwrap(account(otherWallet).toAddress())
        )
    }

    func ledger(active: Int = 10000) throws -> StakingLedger {
        try JSONDecoder().decode(StakingLedger.self, from: JSONSerialization.data(withJSONObject: [
            "stash": Data(repeating: 1, count: 32).base64EncodedString(), "total": String(active + 500),
            "active": String(active), "unlocking": [], "claimedRewards": []
        ]))
    }

    func nomination() throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: [
            "targets": [RewardEngineFixture.first.base64EncodedString()], "submittedIn": "4"
        ]))
    }

    func ready() throws {
        presenter.didReceiveStashItem(result: .success(try stash()))
        presenter.didReceiveStash(result: .success(try account()))
        presenter.didReceiveController(result: .success(try account(otherWallet)))
        presenter.didReceiveCalculator(result: .success(engine))
        presenter.didReceiveStakingLedger(result: .success(try ledger()))
        presenter.didReceiveRewardDestinationAccount(result: .success(.restake))
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1000)))
        presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
    }

    func selectPayoutWithFee() {
        presenter.selectPayoutDestination()
        presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
    }

    func model() throws -> ChangeRewardDestinationViewModel { try XCTUnwrap(view.rewards.last ?? nil) }
}
