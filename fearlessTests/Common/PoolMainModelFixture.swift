import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class PoolMainModelFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-model", symbol: "POOL", precision: 2)
    let wallet = AccountGenerator.generateMetaAccount()
    let factory: StakingPoolMainViewModelFactory
    let locale = Locale(identifier: "en")
    init() {
        factory = StakingPoolMainViewModelFactory(wallet: wallet)
        factory.replaceBalanceViewModelFactory(balanceViewModelFactory: BalanceViewModelFactory(
            targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet
        ))
    }

    func member() throws -> StakingPoolMember {
        let object: [String: Any] = [
            "poolId": "17", "points": "1234", "lastRecordedRewardCounter": "0",
            "unbondingEras": [["era": "6", "value": "100"], ["era": "7", "value": "200"],
                              ["era": "8", "value": "400"]]
        ]
        return try JSONDecoder()
            .decode(StakingPoolMember.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func pool(_ state: String) throws -> StakingPool {
        let account = Data(repeating: 1, count: 32).base64EncodedString()
        let object: [String: Any] = [
            "points": "3000", "state": [state], "memberCounter": "2",
            "roles": ["depositor": account, "root": account]
        ]
        let info = try JSONDecoder()
            .decode(StakingPoolInfo.self, from: JSONSerialization.data(withJSONObject: object))
        return StakingPool(id: "17", info: info, name: "Example")
    }

    func nomination() throws -> Nomination {
        let object: [String: Any] = ["targets": [Data(repeating: 2, count: 32).base64EncodedString()],
                                     "submittedIn": "5"]
        return try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func model(
        state: String = "Open",
        era: EraIndex? = 7,
        nominated: Bool = false,
        pending: BigUInt = 56
    ) throws -> NominationViewModelProtocol {
        let nomination = nominated ? try self.nomination() : nil
        return try XCTUnwrap(factory.buildNominatorStateViewModel(
            stakeInfo: member(), chainAsset: asset, era: era, poolInfo: pool(state),
            nomination: nomination, pendingRewards: pending
        )).value(for: locale)
    }

    func estimate(
        amount: Decimal?,
        account: AccountInfo? = nil,
        calculator: RewardCalculatorEngineProtocol? = nil
    ) -> StakingEstimationViewModel {
        factory.createEstimationViewModel(
            for: asset,
            accountInfo: account,
            amount: amount,
            priceData: nil,
            calculatorEngine: calculator
        )
    }
}
