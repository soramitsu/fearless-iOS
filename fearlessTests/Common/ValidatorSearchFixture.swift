import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ValidatorSearchFixture {
    enum Mode: CaseIterable { case relay, parachain }
    let output: ValidatorSearchOutput
    let models: ValidatorInfoFactoryFixture
    var state: ValidatorSearchViewModelState
    let factory: ValidatorSearchViewModelFactoryProtocol
    let filtered: () -> [String]
    let selected: () -> [String]
    let full: () -> [String]
    let receive: (String?, Double) -> Void
    let fail: (Error) -> Void

    init(_ mode: Mode, selectedAddresses: [String] = [], blocked: Bool = false) {
        let output = ValidatorSearchOutput()
        let models = ValidatorInfoFactoryFixture()
        self.output = output
        self.models = models
        let addresses = ["addr-A", "addr-B", "other-C"]
        switch mode {
        case .relay:
            let validators = zip(addresses, [5.0, 20.0, 10.0]).map { address, reward in
                Self.relay(address, reward: reward, blocked: blocked && address == "addr-A")
            }
            let value = ValidatorSearchRelaychainViewModelState(
                fullValidatorList: validators,
                selectedValidatorList: validators.filter { selectedAddresses.contains($0.address) },
                delegate: output
            )
            state = value
            factory = ValidatorSearchRelaychainViewModelFactory(
                iconGenerator: models.icon, balanceViewModelFactory: models.balance
            )
            filtered = { value.filteredValidatorList.map(\.address) }
            selected = { value.selectedValidatorList.map(\.address) }
            full = { value.fullValidatorList.map(\.address) }
            receive = { address, reward in
                value.didReceiveValidatorInfo(address.map { Self.relay($0, reward: reward) })
            }
            fail = value.didReceiveError
        case .parachain:
            let validators = zip(addresses, [5.0, 20.0, 10.0]).map { Self.collator($0.0, reward: $0.1) }
            let value = ValidatorSearchParachainViewModelState(
                fullValidatorList: validators,
                selectedValidatorList: validators.filter { selectedAddresses.contains($0.address) },
                delegate: output
            )
            state = value
            factory = ValidatorSearchParachainViewModelFactory(
                iconGenerator: models.icon, balanceViewModelFactory: models.balance,
                chainAsset: SendPresenterFixture.chainAsset(chainId: "search", symbol: "TST", precision: 2)
            )
            filtered = { value.filteredValidatorList.map(\.address) }
            selected = { value.selectedValidatorList.map(\.address) }
            full = { value.fullValidatorList.map(\.address) }
            receive = { address, reward in
                value.didReceiveValidatorInfo(address.map { Self.collator($0, reward: reward) })
            }
            fail = value.didReceiveError
        }
        state.setStateListener(output)
    }

    func search(_ query: String) throws -> ValidatorSearchViewModel {
        state.searchString = query
        state.performSearch()
        return try render()
    }

    func render() throws -> ValidatorSearchViewModel {
        let model = try XCTUnwrap(factory.buildViewModel(viewModelState: state, locale: models.locale))
        state.updateViewModel(model)
        return model
    }

    private static func relay(_ address: String, reward: Double, blocked: Bool = false) -> SelectedValidatorInfo {
        SelectedValidatorInfo(
            address: address, identity: identity(address),
            stakeInfo: ValidatorStakeInfo(totalStake: 20, stakeReturn: Decimal(reward) / 100, maxNominatorsRewarded: 2),
            blocked: blocked
        )
    }

    private static func collator(_ address: String, reward: Double) -> ParachainStakingCandidateInfo {
        ParachainStakingCandidateInfo(
            address: address, owner: Data(address.utf8), amount: AmountDecimal(value: 20),
            metadata: nil, identity: identity(address),
            subqueryData: SubqueryCollatorAprInfo(collatorId: address, apr: reward)
        )
    }

    private static func identity(_ address: String) -> AccountIdentity? {
        switch address {
        case "addr-A": return AccountIdentity(name: "Alice", parentName: "Group")
        case "addr-B": return AccountIdentity(name: "ALPINE")
        default: return nil
        }
    }
}

final class ValidatorSearchOutput: ValidatorSearchModelStateListener,
    ValidatorSearchRelaychainDelegate, ValidatorSearchParachainDelegate {
    var changed = 0
    var stopped = 0
    var started = 0
    var errors: [Error] = []
    var misses: [Data] = []
    var models: [ValidatorSearchViewModel] = []
    var applied: [[String]] = []

    func modelStateDidChanged(viewModelState _: ValidatorSearchViewModelState) {
        changed += 1
    }

    func viewModelChanged(_ viewModel: ValidatorSearchViewModel) {
        models.append(viewModel)
    }

    func didStartLoading() {
        started += 1
    }

    func didStopLoading() {
        stopped += 1
    }

    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didNotFoundLocalValidator(accountId: AccountId) {
        misses.append(accountId)
    }

    func validatorSearchDidUpdate(selectedValidatorList: [SelectedValidatorInfo]) {
        applied.append(selectedValidatorList.map(\.address))
    }

    func validatorSearchDidUpdate(selectedValidatorList: [ParachainStakingCandidateInfo]) {
        applied.append(selectedValidatorList.map(\.address))
    }
}
