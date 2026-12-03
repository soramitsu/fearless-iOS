import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ValidatorSearchScreenFixture {
    let output = ValidatorSearchScreenOutput()
    let screen: ValidatorSearchViewController

    init(load: Bool = true) throws {
        screen = ValidatorSearchViewController(
            presenter: output, localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        if load {
            screen.loadViewIfNeeded()
            screen.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            screen.view.layoutIfNeeded()
        }
    }

    static func cell(name: String? = "Validator A", selected: Bool = false,
                     warning: Bool = false, error: Bool = false) -> ValidatorSearchCellViewModel {
        ValidatorSearchCellViewModel(
            icon: nil, name: name, address: "synthetic-validator-address",
            detailsAttributedString: NSAttributedString(string: "12% reward"), detailsAux: "5 nominators",
            shouldShowWarning: warning, shouldShowError: error, isSelected: selected
        )
    }

    func bind(_ cells: [ValidatorSearchCellViewModel], changed: Bool = false) {
        screen.didReload(ValidatorSearchViewModel(headerViewModel: nil, cellViewModels: cells,
                                                 differsFromInitial: changed))
    }
}

final class ValidatorSearchScreenOutput: ValidatorSearchPresenterProtocol {
    var events: [String] = []
    var searches: [String] = []
    var selections: [Int] = []
    var info: [Int] = []
    func setup() { events.append("setup") }
    func changeValidatorSelection(at index: Int) { selections.append(index) }
    func search(for textEntry: String) { searches.append(textEntry) }
    func didSelectValidator(at index: Int) { info.append(index) }
    func applyChanges() { events.append("apply") }
    func applyLocalization() {}
}
