import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class YourValidatorScreenFixture {
    let presenter = YourValidatorScreenPresenter()
    let view: YourValidatorListViewController
    init() throws {
        view = YourValidatorListViewController(
            presenter: presenter, localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        view.loadViewIfNeeded()
    }

    static func validator(_ address: String = "account-1", named: Bool = true) -> YourValidatorViewModel {
        YourValidatorViewModel(
            address: address, name: named ? "Alice" : nil, amount: "3", apy: NSAttributedString(string: "8.5%"),
            staked: "3 PARA", shouldHaveWarning: false, shouldHaveError: false
        )
    }

    func show(
        _ sections: [YourValidatorListSection], warning: Bool = false, canSelect: Bool = true
    ) {
        view.reload(state: .validatorList(viewModel: YourValidatorListViewModel(
            allValidatorWithoutRewards: warning, sections: sections, userCanSelectValidators: canSelect
        )))
    }

    func showOne(canSelect: Bool = true) {
        show([YourValidatorListSection(status: .stakeAllocated, validators: [Self.validator()])], canSelect: canSelect)
    }
}

final class YourValidatorScreenPresenter: YourValidatorListPresenterProtocol {
    var loads = 0
    var appearances = 0
    var retries = 0
    var changes = 0
    var selected: [YourValidatorViewModel] = []
    func retry() { retries += 1 }
    func didSelectValidator(viewModel: YourValidatorViewModel) { selected.append(viewModel) }
    func changeValidators() { changes += 1 }
    func didLoad(view _: YourValidatorListViewProtocol) { loads += 1 }
    func willAppear(view _: YourValidatorListViewProtocol) { appearances += 1 }
}
