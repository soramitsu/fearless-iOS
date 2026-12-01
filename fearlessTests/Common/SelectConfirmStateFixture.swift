import BigInt
import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class SelectConfirmStateFixture {
    enum Mode: CaseIterable { case relayExisting, relayInitiated, poolExisting, poolInitiated, parachain }
    let validation = StakingValidatorFixture()
    let output = SelectConfirmOutput()
    let calls = SelectConfirmCallProbe()
    let queue = OperationQueue()
    let asset = SendPresenterFixture.chainAsset(chainId: "confirm-state", symbol: "TST", precision: 2)
    let wallet = AccountGenerator.generateMetaAccount()
    let targets = [SelectedValidatorInfo(address: "validator-B"), SelectedValidatorInfo(address: "validator-A")]
    let amount = Decimal(1234) / 100
    let error = NSError(domain: "select-confirm-fixture", code: 73)
    var manager: OperationManager {
        OperationManager(operationQueue: queue)
    }

    var payout: fearless.ChainAccountResponse {
        fearless.ChainAccountResponse(
            chainId: asset.chain.chainId, accountId: Data(repeating: 9, count: 32),
            publicKey: Data(repeating: 9, count: 32), name: "Separate recipient", cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: false, walletId: "payout"
        )
    }

    func bonding(payout: Bool) -> InitiatedBonding {
        InitiatedBonding(amount: amount, rewardDestination: payout ? .payout(account: self.payout) : .restake)
    }

    func existing(payout: Bool, nominated: Bool) -> ExistingBonding {
        ExistingBonding(
            stashAddress: "original-stash", controllerAccount: validation.account(), amount: amount,
            rewardDestination: payout ? .payout(account: self.payout.toAddress() ?? "") : .restake,
            selectedTargets: nominated ? targets : nil
        )
    }

    func relayExisting(payout: Bool = false, nominated: Bool = true)
        -> SelectValidatorsConfirmRelaychainExistingViewModelState {
        let state = SelectValidatorsConfirmRelaychainExistingViewModelState(
            targets: targets, maxTargets: 16, existingBonding: existing(payout: payout, nominated: nominated),
            chainAsset: asset, wallet: wallet, operationManager: manager,
            dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func relayInitiated(payout: Bool = false) -> SelectValidatorsConfirmRelaychainInitiatedViewModelState {
        let state = SelectValidatorsConfirmRelaychainInitiatedViewModelState(
            targets: targets, maxTargets: 16, initiatedBonding: bonding(payout: payout), chainAsset: asset,
            wallet: wallet, dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func poolExisting(
        payout: Bool = false,
        nominated: Bool = true
    ) -> SelectValidatorsConfirmPoolExistingViewModelState {
        let state = SelectValidatorsConfirmPoolExistingViewModelState(
            poolId: 37, targets: targets, maxTargets: 16, existingBonding: existing(
                payout: payout,
                nominated: nominated
            ),
            chainAsset: asset, wallet: wallet, operationManager: manager,
            dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func poolInitiated(payout: Bool = false) -> SelectValidatorsConfirmPoolInitiatedViewModelState {
        let state = SelectValidatorsConfirmPoolInitiatedViewModelState(
            poolId: 37, targets: targets, maxTargets: 16, initiatedBonding: bonding(payout: payout),
            chainAsset: asset, wallet: wallet, dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func parachain(metadata: Bool = true) throws -> SelectValidatorsConfirmParachainViewModelState {
        let candidate = try ParachainStakingCandidateInfo(
            address: "collator", owner: Data(repeating: 3, count: 32), amount: AmountDecimal(value: 20),
            metadata: metadata ? candidateMetadata() : nil, identity: nil, subqueryData: nil
        )
        let state = SelectValidatorsConfirmParachainViewModelState(
            target: candidate, maxTargets: 1, initiatedBonding: bonding(payout: false), chainAsset: asset,
            wallet: wallet, dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) throws -> SelectConfirmHandle {
        switch mode {
        case .relayExisting:
            let state = relayExisting()
            return SelectConfirmHandle(
                state: state,
                setup: state.didSetup,
                fee: state.didReceive(paymentInfo:),
                account: state.didReceiveAccountInfo(result:),
                feeError: state.didReceive(feeError:),
                started: state.didStartNomination,
                completed: state.didCompleteNomination(txHash:),
                failed: state.didFailNomination(error:)
            )
        case .relayInitiated:
            let state = relayInitiated()
            return SelectConfirmHandle(
                state: state,
                setup: state.didSetup,
                fee: state.didReceive(paymentInfo:),
                account: state.didReceiveAccountInfo(result:),
                feeError: state.didReceive(feeError:),
                started: state.didStartNomination,
                completed: state.didCompleteNomination(txHash:),
                failed: state.didFailNomination(error:)
            )
        case .poolExisting:
            return poolHandle(existing: true)
        case .poolInitiated:
            return poolHandle(existing: false)
        case .parachain:
            let state = try parachain()
            return SelectConfirmHandle(
                state: state,
                setup: state.didSetup,
                fee: state.didReceive(paymentInfo:),
                account: state.didReceiveAccountInfo(result:),
                feeError: state.didReceiveFeeError,
                started: state.didStartNomination,
                completed: state.didCompleteNomination(txHash:),
                failed: state.didFailNomination(error:)
            )
        }
    }

    private func poolHandle(existing: Bool) -> SelectConfirmHandle {
        if existing {
            let state = poolExisting()
            return SelectConfirmHandle(
                state: state,
                setup: state.didSetup,
                fee: state.didReceive(paymentInfo:),
                account: state.didReceiveAccountInfo(result:),
                feeError: state.didReceive(feeError:),
                started: state.didStartNomination,
                completed: state.didCompleteNomination(txHash:),
                failed: state.didFailNomination(error:)
            )
        } else {
            let state = poolInitiated()
            return SelectConfirmHandle(
                state: state,
                setup: state.didSetup,
                fee: state.didReceive(paymentInfo:),
                account: state.didReceiveAccountInfo(result:),
                feeError: state.didReceive(feeError:),
                started: state.didStartNomination,
                completed: state.didCompleteNomination(txHash:),
                failed: state.didFailNomination(error:)
            )
        }
    }

    func account(free: BigUInt, frozen: BigUInt = 0) -> AccountInfo {
        AccountInfo(
            nonce: 0,
            consumers: 0,
            providers: 1,
            data: AccountData(free: free, reserved: 8888, frozen: frozen)
        )
    }

    func network(minimum: BigUInt) -> NetworkStakingInfo {
        .parachain(
            baseInfo: BaseStakingInfo(
                lockUpPeriod: 4,
                minimalBalance: 0,
                minStakeAmongActiveNominators: minimum
            ),
            parachainInfo: ParachainStakingInfo(rewardPaymentDelay: 2)
        )
    }

    func candidateMetadata() throws -> ParachainStakingCandidateMetadata {
        let data = try JSONSerialization.data(withJSONObject: [
            "bond": "400", "delegationCount": "7", "totalCounted": "2000",
            "lowestTopDelegationAmount": "500", "highestBottomDelegationAmount": "200",
            "lowestBottomDelegationAmount": "100", "topCapacity": ["Partial"], "bottomCapacity": ["Empty"],
            "status": ["Active"]
        ])
        return try JSONDecoder().decode(ParachainStakingCandidateMetadata.self, from: data)
    }

    func setup(_ action: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTestExpectation(description: "Confirmation model published")
        output.onConfirmation = { ready.fulfill() }
        action()
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 2), .completed, file: file, line: line)
        output.onConfirmation = nil
    }

    func check(
        _ state: SelectValidatorsConfirmViewModelState,
        errors: [String?],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let validators = state.validators(using: validation.locale)
        XCTAssertEqual(validators.count, errors.count, file: file, line: line)
        for (validator, expected) in zip(validators, errors) {
            validation.check(validator, expected, file: file, line: line)
        }
    }
}
