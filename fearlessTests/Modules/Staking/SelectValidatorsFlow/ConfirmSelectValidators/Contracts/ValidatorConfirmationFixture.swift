@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

final class ValidatorConfirmationFixture {
    let data = SelectConfirmStateFixture()
    let locale = Locale(identifier: "en_US")
    var balanceFactory: BalanceViewModelFactory {
        BalanceViewModelFactory(targetAssetInfo: data.asset.asset.displayInfo, selectedMetaAccount: data.wallet)
    }

    func factory(_ mode: SelectConfirmStateFixture.Mode) -> SelectValidatorsConfirmViewModelFactoryProtocol {
        let icons = ValidatorInfoIconProbe()
        switch mode {
        case .relayExisting: return SelectValidatorsConfirmRelaychainExistingViewModelFactory(balanceViewModelFactory: balanceFactory, iconGenerator: icons, chainAsset: data.asset)
        case .relayInitiated: return SelectValidatorsConfirmRelaychainInitiatedViewModelFactory(balanceViewModelFactory: balanceFactory, iconGenerator: icons, chainAsset: data.asset)
        case .poolExisting: return SelectValidatorsConfirmPoolExistingViewModelFactory(balanceViewModelFactory: balanceFactory, iconGenerator: icons, chainAsset: data.asset)
        case .poolInitiated: return SelectValidatorsConfirmPoolInitiatedViewModelFactory(balanceViewModelFactory: balanceFactory, iconGenerator: icons, chainAsset: data.asset)
        case .parachain: return SelectValidatorsConfirmParachainViewModelFactory(balanceViewModelFactory: balanceFactory, iconGenerator: icons, chainAsset: data.asset)
        }
    }

    func ready(_ mode: SelectConfirmStateFixture.Mode) throws -> SelectConfirmHandle {
        let handle = try data.handle(mode)
        data.setup(handle.setup)
        (handle.state as? SelectValidatorsConfirmParachainViewModelState)?
            .didReceiveDelegatorState(state: nil)
        handle.fee(RuntimeDispatchInfo(feeValue: 125))
        handle.account(.success(data.account(free: 10000)))
        return handle
    }
}

final class ValidatorConfirmationScreenPresenter: SelectValidatorsConfirmPresenterProtocol {
    var events: [String] = []
    func setup() {
        events.append("setup")
    }

    func selectWalletAccount() {
        events.append("wallet")
    }

    func selectPayoutAccount() {
        events.append("payout")
    }

    func selectCollatorAccount() {
        events.append("collator")
    }

    func proceed() {
        events.append("proceed")
    }
}
