import Foundation

final class SelectedValidatorListRelaychainViewModelState: SelectedValidatorListViewModelState {
    weak var delegate: SelectedValidatorListDelegate?
    var stateListener: SelectedValidatorListModelStateListener?
    let maxTargets: Int
    let baseFlow: SelectedValidatorListFlow
    private(set) var selectedValidatorList: [SelectedValidatorInfo]

    init(
        baseFlow: SelectedValidatorListFlow,
        maxTargets: Int,
        selectedValidatorList: [SelectedValidatorInfo],
        delegate: SelectedValidatorListDelegate?
    ) {
        self.baseFlow = baseFlow
        self.delegate = delegate
        self.maxTargets = maxTargets
        self.selectedValidatorList = selectedValidatorList
    }

    func setStateListener(_ stateListener: SelectedValidatorListModelStateListener?) {
        self.stateListener = stateListener
    }

    func validatorInfoFlow(validatorIndex: Int) -> ValidatorInfoFlow? {
        guard selectedValidatorList.indices.contains(validatorIndex) else { return nil }
        let validator = selectedValidatorList[validatorIndex]
        switch baseFlow {
        case .poolInitiated, .poolExisting:
            return .pool(validatorInfo: validator, address: nil)
        case .relaychainInitiated, .relaychainExisting:
            return .relaychain(validatorInfo: validator, address: nil)
        case .parachain:
            return nil
        }
    }

    func selectValidatorsConfirmFlow() -> SelectValidatorsConfirmFlow? {
        guard !selectedValidatorList.isEmpty else { return nil }
        switch baseFlow {
        case let .relaychainInitiated(_, maxTargets, state):
            return .relaychainInitiated(targets: selectedValidatorList, maxTargets: maxTargets, bonding: state)
        case let .relaychainExisting(_, maxTargets, state):
            return .relaychainExisting(targets: selectedValidatorList, maxTargets: maxTargets, bonding: state)
        case .parachain:
            return nil
        case let .poolInitiated(_, poolId, maxTargets, state):
            return .poolInitiated(
                poolId: poolId,
                targets: selectedValidatorList,
                maxTargets: maxTargets,
                bonding: state
            )
        case let .poolExisting(_, poolId, maxTargets, state):
            return .poolExisting(poolId: poolId, targets: selectedValidatorList, maxTargets: maxTargets, bonding: state)
        }
    }
}

extension SelectedValidatorListRelaychainViewModelState: SelectedValidatorListUserInputHandler {
    func removeItem(at index: Int) {
        guard selectedValidatorList.indices.contains(index) else { return }
        let validator = selectedValidatorList[index]

        selectedValidatorList.remove(at: index)

        stateListener?.validatorRemovedAtIndex(index, viewModelState: self)

        delegate?.didRemove(validatorAddress: validator.address)
    }
}
