import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

struct ParachainBalanceFixture {
    let state: StakingBalanceParachainViewModelState
    let factory: StakingBalanceParachainViewModelFactory
    let wallet = AccountGenerator.generateMetaAccount()

    init() throws {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 0, addressPrefix: 42)
        let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 2)
        let chainAsset = ChainAsset(chain: chain, asset: asset)
        let owner = Data(repeating: 2, count: 32)
        let delegation = try JSONDecoder().decode(
            ParachainStakingDelegation.self,
            from: JSONSerialization.data(withJSONObject: [
                "owner": owner.base64EncodedString(),
                "amount": "500"
            ])
        )
        let collator = ParachainStakingCandidateInfo(
            address: "collator",
            owner: owner,
            amount: .init(value: 500),
            metadata: nil,
            identity: nil,
            subqueryData: nil
        )
        state = StakingBalanceParachainViewModelState(
            chainAsset: chainAsset,
            wallet: wallet,
            dataValidatingFactory: StakingDataValidatingFactory(presentable: BalanceErrorPresenter()),
            collator: collator,
            delegation: delegation
        )
        factory = StakingBalanceParachainViewModelFactory(
            chainAsset: chainAsset,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.displayInfo,
                selectedMetaAccount: wallet
            ),
            timeFormatter: TotalTimeFormatter()
        )
    }

    func model() throws -> StakingBalanceViewModel {
        try XCTUnwrap(factory.buildViewModel(viewModelState: state, priceData: nil))
            .value(for: Locale(identifier: "en"))
    }

    func setRound(_ current: UInt32, first: UInt32 = 100, length: UInt32 = 100) throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "current": String(current),
            "first": String(first),
            "length": String(length)
        ])
        state.didReceiveCurrentRound(round: try JSONDecoder().decode(
            ParachainStakingRoundInfo.self,
            from: data
        ))
    }

    func request(
        round: UInt32,
        amount: UInt64,
        action: String = "revoke",
        delegator: Data? = nil
    ) throws -> ParachainStakingScheduledRequest {
        let data = try JSONSerialization.data(withJSONObject: [
            "delegator": try XCTUnwrap(delegator ?? wallet.substrateAccountId).base64EncodedString(),
            "whenExecutable": String(round), "action": [action, String(amount)]
        ])
        return try JSONDecoder().decode(ParachainStakingScheduledRequest.self, from: data)
    }

    func prepareHistory(
        current: UInt32,
        first: UInt32,
        length: UInt32,
        block: UInt32?,
        target: UInt32
    ) throws {
        try setRound(current, first: first, length: length)
        state.didReceiveCurrentBlock(currentBlock: block)
        state.didReceiveSubqueryData(BalanceHistoryStub(items: []))
        state.didReceiveScheduledRequests(requests: [try request(round: target, amount: 125)])
    }
}

private final class BalanceErrorPresenter: StakingErrorPresentable, SheetAlertPresentable, ErrorPresentable {}

struct BalanceHistoryStub: DelegatorHistoryResponse {
    let items: [DelegatorHistoryItem]
    func history(for _: String) -> [DelegatorHistoryItem] {
        items
    }
}

struct BalanceHistoryItem: DelegatorHistoryItem {
    let type: SubqueryDelegationAction = .unstake
    let blockNumber: Int
    let amount: BigUInt
}
