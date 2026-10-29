import Foundation
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class ValidatorSearchPresenterFixture {
    enum Mode: CaseIterable { case relay, parachain }
    let asset: ChainAsset
    let wallet: MetaAccountModel
    let models: ValidatorInfoFactoryFixture
    let view: ValidatorSearchViewProbe
    let router: ValidatorPresenterRouter
    let remote: ValidatorSearchCompletionControl
    let delegate: ValidatorSearchApplyProbe
    let state: ValidatorSearchViewModelState
    let presenter: ValidatorSearchPresenter
    let addresses: [String]
    let strategy: ValidatorSearchStrategy
    let sourceAddresses: () -> [String]

    init(_ mode: Mode = .relay, initiallySelected: Bool = false, blocked: Bool = false) throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "presenter-search", symbol: "TST", precision: 2)
        let wallet = AccountGenerator.generateMetaAccount()
        let models = ValidatorInfoFactoryFixture()
        let view = ValidatorSearchViewProbe()
        let router = ValidatorPresenterRouter()
        let remote = ValidatorSearchCompletionControl()
        let delegate = ValidatorSearchApplyProbe()
        let addresses = try (1 ... 5).map {
            try AddressFactory.address(for: Data(repeating: UInt8($0), count: 32), chain: asset.chain)
        }
        let session = mode == .relay
            ? ValidatorSearchSession.relay(
                addresses,
                models: models,
                remote: remote,
                selection: (delegate: delegate, selected: initiallySelected),
                blocked: blocked
            )
            : ValidatorSearchSession.parachain(
                addresses,
                models: models,
                asset: asset,
                remote: remote,
                selection: (delegate: delegate, selected: initiallySelected)
            )
        let interactor = ValidatorSearchInteractor(strategy: session.strategy)
        let presenter = try ValidatorSearchPresenter(
            wireframe: router, interactor: interactor, viewModelFactory: session.factory, viewModelState: session.state,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), chainAsset: asset, wallet: wallet
        )
        self.asset = asset
        self.wallet = wallet
        self.models = models
        self.view = view
        self.router = router
        self.remote = remote
        self.delegate = delegate
        state = session.state
        self.presenter = presenter
        self.addresses = addresses
        strategy = session.strategy
        sourceAddresses = session.sourceAddresses
        presenter.view = view
        delegate.onApply = { [weak router] in router?.events.append("apply") }
        presenter.setup()
    }

    deinit {
        delegate.onApply = nil
    }

    func query(_ text: String) {
        presenter.search(for: text)
    }

    func receive(_ validator: Int?, request: Int = 0, in test: XCTestCase) throws {
        let values = validator.map { [remote.validators[$0]] } ?? []
        try remote.complete(request, .success(values))
        remote.drainMain(test)
    }

    func fail(_ error: Error, request: Int = 0, in test: XCTestCase) throws {
        try remote.complete(request, .failure(error))
        remote.drainMain(test)
    }

    func model() throws -> ValidatorSearchViewModel {
        try XCTUnwrap(view.model)
    }

    func shown() -> [String] {
        view.model?.cellViewModels.map(\.address) ?? []
    }

    func request(_ index: Int = 3) {
        query(addresses[index])
    }
}

struct ValidatorSearchSession {
    let state: ValidatorSearchViewModelState
    let factory: ValidatorSearchViewModelFactoryProtocol
    let strategy: ValidatorSearchStrategy
    let sourceAddresses: () -> [String]
    static let names = ["Alice", "ALPINE", "Charlie", "Remote Delta", "Remote Echo"]
    static let rewards: [Decimal] = [
        Decimal(125) / 1000,
        Decimal(25) / 100,
        Decimal(5) / 100,
        Decimal(4) / 100,
        Decimal(9) / 100
    ]

    static func relay(
        _ addresses: [String], models: ValidatorInfoFactoryFixture,
        remote: ValidatorSearchCompletionControl,
        selection: (delegate: ValidatorSearchApplyProbe, selected: Bool), blocked: Bool
    ) -> ValidatorSearchSession {
        let values = CustomValidatorFixture()
        let validators = addresses.enumerated().map { index, address in
            values.relay(
                address,
                reward: rewards[index],
                identity: AccountIdentity(name: names[index]),
                blocked: blocked && index == 0
            )
        }
        remote.validators = validators
        let state = ValidatorSearchRelaychainViewModelState(
            fullValidatorList: Array(validators.prefix(3)),
            selectedValidatorList: selection.selected ? [validators[0]] : [], delegate: selection.delegate
        )
        return ValidatorSearchSession(
            state: state,
            factory: ValidatorSearchRelaychainViewModelFactory(
                iconGenerator: models.icon,
                balanceViewModelFactory: models.balance
            ),
            strategy: ValidatorSearchRelaychainStrategy(
                validatorOperationFactory: remote.factory, operationManager: remote.manager, output: state
            ),
            sourceAddresses: { state.filteredValidatorList.map(\.address) }
        )
    }

    static func parachain(
        _ addresses: [String], models: ValidatorInfoFactoryFixture,
        asset: ChainAsset, remote: ValidatorSearchCompletionControl,
        selection: (delegate: ValidatorSearchApplyProbe, selected: Bool)
    ) -> ValidatorSearchSession {
        let validators = addresses.enumerated().map { index, address in
            ParachainStakingCandidateInfo(
                address: address, owner: Data(repeating: UInt8(index + 1), count: 32), amount: AmountDecimal(value: 20),
                metadata: nil, identity: AccountIdentity(name: names[index]),
                subqueryData: SubqueryCollatorAprInfo(
                    collatorId: address,
                    apr: NSDecimalNumber(decimal: rewards[index] * 100).doubleValue
                )
            )
        }
        let state = ValidatorSearchParachainViewModelState(
            fullValidatorList: Array(validators.prefix(3)),
            selectedValidatorList: selection.selected ? [validators[0]] : [], delegate: selection.delegate
        )
        return ValidatorSearchSession(
            state: state,
            factory: ValidatorSearchParachainViewModelFactory(
                iconGenerator: models.icon,
                balanceViewModelFactory: models.balance,
                chainAsset: asset
            ),
            strategy: ValidatorSearchParachainStrategy(
                validatorOperationFactory: remote.factory, operationManager: remote.manager, output: state
            ),
            sourceAddresses: { state.filteredValidatorList.map(\.address) }
        )
    }
}

final class ValidatorSearchApplyProbe: ValidatorSearchRelaychainDelegate, ValidatorSearchParachainDelegate {
    var applied: [[String]] = []
    var onApply: (() -> Void)?
    func validatorSearchDidUpdate(selectedValidatorList: [SelectedValidatorInfo]) {
        applied.append(selectedValidatorList.map(\.address))
        onApply?()
    }

    func validatorSearchDidUpdate(selectedValidatorList: [ParachainStakingCandidateInfo]) {
        applied.append(selectedValidatorList.map(\.address))
        onApply?()
    }
}
