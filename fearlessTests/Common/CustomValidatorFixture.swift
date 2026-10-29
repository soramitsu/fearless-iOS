import Foundation
import SSFModels
import XCTest
@testable import fearless

struct CustomValidatorFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "custom-validators", symbol: "TST", precision: 2)
    let output = CustomValidatorOutput()
    let bonding = InitiatedBonding(amount: Decimal(1234) / 100, rewardDestination: .restake)

    func existing(_ validators: [SelectedValidatorInfo]) -> ExistingBonding {
        let account = fearless.ChainAccountResponse(
            chainId: asset.chain.chainId, accountId: Data(repeating: 9, count: 32),
            publicKey: Data(repeating: 9, count: 32), name: "Controller", cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: false, walletId: "owner"
        )
        return ExistingBonding(
            stashAddress: "stash", controllerAccount: account, amount: Decimal(1234) / 100,
            rewardDestination: .payout(account: "separate-recipient"), selectedTargets: validators
        )
    }

    func relay(
        _ address: String, reward: Decimal = 1, total: Decimal = 20, delegated: Decimal = 4,
        identity: AccountIdentity? = AccountIdentity(name: "Named"),
        slashed: Bool = false, oversubscribed: Bool = false, nominated: Bool = false, blocked: Bool = false
    ) -> SelectedValidatorInfo {
        SelectedValidatorInfo(
            address: address, identity: identity,
            stakeInfo: ValidatorStakeInfo(
                nominators: [NominatorInfo(address: "nominator", stake: delegated)],
                totalStake: total, stakeReturn: reward, maxNominatorsRewarded: oversubscribed ? 0 : 1
            ),
            myNomination: nominated ? .elected : nil, hasSlashes: slashed, blocked: blocked
        )
    }

    func candidate(
        _ address: String, apr: Double? = 1, identity: Bool = true,
        metadata: ParachainStakingCandidateMetadata? = nil
    ) -> ParachainStakingCandidateInfo {
        ParachainStakingCandidateInfo(
            address: address, owner: Data(address.utf8), amount: AmountDecimal(value: 20),
            metadata: metadata, identity: identity ? AccountIdentity(name: address) : nil,
            subqueryData: apr.map { SubqueryCollatorAprInfo(collatorId: address, apr: $0) }
        )
    }

    func metadata(
        bond: String = "400", total: String = "2000", delegations: String = "7",
        topMinimum: String = "500", bottomMinimum: String = "100", full: Bool = false
    ) throws -> ParachainStakingCandidateMetadata {
        let json = try JSONSerialization.data(withJSONObject: [
            "bond": bond, "delegationCount": delegations, "totalCounted": total,
            "lowestTopDelegationAmount": topMinimum, "highestBottomDelegationAmount": "200",
            "lowestBottomDelegationAmount": bottomMinimum, "topCapacity": [full ? "Full" : "Partial"],
            "bottomCapacity": ["Empty"], "status": ["Active"]
        ])
        return try JSONDecoder().decode(ParachainStakingCandidateMetadata.self, from: json)
    }

    func relayState(
        _ validators: [SelectedValidatorInfo], selected: [SelectedValidatorInfo] = [],
        recommended: [SelectedValidatorInfo] = [], limit: Int = 3
    ) -> CustomValidatorListRelaychainViewModelState {
        let shared = SharedList(items: selected)
        let flow = CustomValidatorListFlow.relaychainInitiated(
            validatorList: validators, recommendedValidatorList: recommended,
            selectedValidatorList: shared, maxTargets: limit, bonding: bonding
        )
        let state = CustomValidatorListRelaychainViewModelState(
            baseFlow: flow, fullValidatorList: validators, recommendedValidatorList: recommended,
            selectedValidatorList: shared, maxTargets: limit
        )
        state.setStateListener(output)
        return state
    }

    func parachainState(
        _ candidates: [ParachainStakingCandidateInfo], selected: [ParachainStakingCandidateInfo] = []
    ) -> CustomValidatorListParachainViewModelState {
        let state = CustomValidatorListParachainViewModelState(
            candidates: candidates, maxTargets: 1, bonding: bonding,
            selectedValidatorList: SharedList(items: selected), chainAsset: asset
        )
        state.setStateListener(output)
        return state
    }

    func render(_ state: CustomValidatorListRelaychainViewModelState) throws -> CustomValidatorListViewModel {
        let models = ValidatorInfoFactoryFixture()
        let factory = CustomValidatorListRelaychainViewModelFactory(
            balanceViewModelFactory: models.balance, iconGenerator: models.icon
        )
        let model = try XCTUnwrap(factory.buildViewModel(
            viewModelState: state, priceData: nil, locale: models.locale, searchText: nil
        ))
        state.updateViewModel(model)
        return model
    }
}

final class CustomValidatorOutput: CustomValidatorListModelStateListener {
    var changed = 0
    var errors: [CustomValidatorListFlowError] = []
    var selectedScreens = 0
    var confirmationScreens = 0

    func modelStateDidChanged(viewModelState _: CustomValidatorListViewModelState) {
        changed += 1
    }

    func didReceiveError(error: CustomValidatorListFlowError) {
        errors.append(error)
    }

    func showSelectedList() {
        selectedScreens += 1
    }

    func showConfirmation() {
        confirmationScreens += 1
    }
}
