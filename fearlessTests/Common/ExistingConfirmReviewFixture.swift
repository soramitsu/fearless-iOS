import Foundation
import XCTest
@testable import fearless

final class ExistingConfirmReviewFixture {
    enum Prior { case missing, empty, populated }
    let fixture: SelectConfirmStateFixture
    let state: SelectValidatorsConfirmViewModelState
    let setup: () -> Void
    let readModel: () -> SelectValidatorsConfirmRelaychainModel?
    let fillCapacity: () -> Void
    let recipient: String
    let pool: Bool

    init(pool: Bool, ownRecipient: Bool = false, prior: Prior = .populated) throws {
        let fixture = SelectConfirmStateFixture()
        let own = try XCTUnwrap(fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())
        let recipient = ownRecipient ? own : try XCTUnwrap(fixture.payout.toAddress())
        let targets: [SelectedValidatorInfo]? = prior == .missing ? nil : (prior == .empty ? [] : fixture.targets)
        let bonding = ExistingBonding(
            stashAddress: "original-stash", controllerAccount: fixture.validation.account(), amount: fixture.amount,
            rewardDestination: .payout(account: recipient), selectedTargets: targets
        )
        self.fixture = fixture
        self.recipient = recipient
        self.pool = pool
        if pool {
            let state = SelectValidatorsConfirmPoolExistingViewModelState(
                poolId: 37, targets: fixture.targets, maxTargets: 16, existingBonding: bonding,
                chainAsset: fixture.asset, wallet: fixture.wallet, operationManager: fixture.manager,
                dataValidatingFactory: fixture.validation.factory, callFactory: fixture.calls
            )
            self.state = state
            setup = state.didSetup
            readModel = { state.confirmationModel }
            fillCapacity = {
                state.didReceiveMaxNominatorsCount(result: .success(10))
                state.didReceiveCounterForNominators(result: .success(10))
                state.balance = 1
                state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
            }
        } else {
            let state = SelectValidatorsConfirmRelaychainExistingViewModelState(
                targets: fixture.targets, maxTargets: 16, existingBonding: bonding,
                chainAsset: fixture.asset, wallet: fixture.wallet, operationManager: fixture.manager,
                dataValidatingFactory: fixture.validation.factory, callFactory: fixture.calls
            )
            self.state = state
            setup = state.didSetup
            readModel = { state.confirmationModel }
            fillCapacity = {
                state.didReceiveMaxNominatorsCount(result: .success(10))
                state.didReceiveCounterForNominators(result: .success(10))
                state.balance = 1
                state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
            }
        }
        state.setStateListener(fixture.output)
    }

    func model() throws -> SelectValidatorsConfirmRelaychainModel {
        fixture.setup(setup)
        return try XCTUnwrap(readModel())
    }

    func destination() throws -> DisplayAddress {
        let model = try model()
        guard case let .payout(value) = model.rewardDestination else {
            XCTFail("Missing payout recipient")
            throw URLError(.badServerResponse)
        }
        return value
    }
}
