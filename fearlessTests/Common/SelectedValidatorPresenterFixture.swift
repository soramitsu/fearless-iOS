import Foundation
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class SelectedValidatorPresenterFixture {
    enum Mode: CaseIterable { case relayInitiated, relayExisting, poolInitiated, poolExisting, parachain }
    let values: CustomValidatorFixture
    let asset: ChainAsset
    let wallet: MetaAccountModel
    let view: SelectedValidatorViewProbe
    let router: ValidatorPresenterRouter
    let delegate: SelectedValidatorRemovalProbe
    let state: SelectedValidatorListViewModelState
    let presenter: SelectedValidatorListPresenter
    let validators: [SelectedValidatorInfo]
    let candidates: [ParachainStakingCandidateInfo]
    let models: ValidatorInfoFactoryFixture

    init(_ mode: Mode = .relayInitiated, count: Int = 3, limit: Int = 3) throws {
        let values = CustomValidatorFixture()
        let asset = values.asset
        let wallet = AccountGenerator.generateMetaAccount()
        let view = SelectedValidatorViewProbe()
        let router = ValidatorPresenterRouter()
        let delegate = SelectedValidatorRemovalProbe()
        let models = ValidatorInfoFactoryFixture()
        let validators = Self.validators(values)
        let candidates = try Self.candidates(values)
        let selected = Array(validators.prefix(count))
        let collators = Array(candidates.prefix(count))
        let flow = Self.flow(mode, values: values, validators: selected, candidates: collators, limit: limit)
        let state: SelectedValidatorListViewModelState
        let factory: SelectedValidatorListViewModelFactoryProtocol
        if mode == .parachain {
            state = SelectedValidatorListParachainViewModelState(
                baseFlow: flow, maxTargets: limit, selectedValidatorList: collators,
                delegate: delegate, bonding: values.bonding
            )
            factory = SelectedValidatorListParachainViewModelFactory(
                iconGenerator: models.icon, chainAsset: asset, balanceViewModelFactory: models.balance
            )
        } else {
            state = SelectedValidatorListRelaychainViewModelState(
                baseFlow: flow, maxTargets: limit, selectedValidatorList: selected, delegate: delegate
            )
            factory = SelectedValidatorListRelaychainViewModelFactory(
                iconGenerator: models.icon, balanceViewModelFactory: models.balance
            )
        }
        let presenter = try SelectedValidatorListPresenter(
            wireframe: router, viewModelFactory: factory, viewModelState: state,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), chainAsset: asset, wallet: wallet
        )
        self.values = values
        self.asset = asset
        self.wallet = wallet
        self.view = view
        self.router = router
        self.delegate = delegate
        self.state = state
        self.presenter = presenter
        self.validators = validators
        self.candidates = candidates
        self.models = models
        presenter.view = view
        presenter.setup()
    }

    private static func validators(_ values: CustomValidatorFixture) -> [SelectedValidatorInfo] {
        [
            values.relay("A", reward: Decimal(125) / 1000, identity: AccountIdentity(name: "Alice")),
            values.relay("B", reward: Decimal(25) / 100, slashed: true, oversubscribed: true),
            values.relay("C", identity: nil)
        ]
    }

    private static func candidates(_ values: CustomValidatorFixture) throws -> [ParachainStakingCandidateInfo] {
        try [
            values.candidate("A", apr: 12.5, metadata: values.metadata()),
            values.candidate("B", apr: 25, metadata: values.metadata()),
            values.candidate("C", apr: nil, identity: false)
        ]
    }

    private static func flow(
        _ mode: Mode, values: CustomValidatorFixture, validators: [SelectedValidatorInfo],
        candidates: [ParachainStakingCandidateInfo], limit: Int
    ) -> SelectedValidatorListFlow {
        switch mode {
        case .relayInitiated:
            return .relaychainInitiated(validatorList: validators, maxTargets: limit, state: values.bonding)
        case .relayExisting:
            return .relaychainExisting(validatorList: validators, maxTargets: limit, state: values.existing(validators))
        case .poolInitiated:
            return .poolInitiated(validatorList: validators, poolId: 73, maxTargets: limit, state: values.bonding)
        case .poolExisting:
            return .poolExisting(
                validatorList: validators,
                poolId: 73,
                maxTargets: limit,
                state: values.existing(validators)
            )
        case .parachain:
            return .parachain(collators: candidates, maxTargets: limit, state: values.bonding)
        }
    }

    deinit { state.setStateListener(nil) }
    func model() throws -> SelectedValidatorListViewModel {
        try XCTUnwrap(view.models.last)
    }

    func shown() -> [String] {
        view.models.last?.cellViewModels.map(\.address) ?? []
    }

    func confirmation() throws -> SelectValidatorsConfirmFlow {
        XCTAssertEqual(router.confirmations.count, 1)
        return try XCTUnwrap(router.confirmations.first).flow
    }
}

enum ValidatorPresenterPayload {
    static func address(_ flow: ValidatorInfoFlow) -> String? {
        switch flow {
        case let .relaychain(info, address), let .pool(info, address): return info?.address ?? address
        case let .parachain(candidate): return candidate.address
        }
    }

    static func targets(_ flow: SelectValidatorsConfirmFlow) -> [String] {
        switch flow {
        case let .relaychainInitiated(targets, _, _), let .relaychainExisting(targets, _, _),
             let .poolInitiated(_, targets, _, _), let .poolExisting(_, targets, _, _):
            return targets.map(\.address)
        case let .parachain(target, _, _): return [target.address]
        }
    }
}
