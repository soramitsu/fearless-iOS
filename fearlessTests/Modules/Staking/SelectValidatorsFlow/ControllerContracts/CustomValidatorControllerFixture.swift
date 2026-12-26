import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class CustomValidatorControllerFixture {
    let presenter = CustomValidatorControllerProbe()
    let view: CustomValidatorListViewController
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

    init(language: String = "en", initialModel: CustomValidatorListViewModel? = nil) throws {
        let controller = try CustomValidatorListViewController(
            presenter: presenter,
            localizationManager: XCTUnwrap(LocalizationManager(localization: language))
        )
        view = controller
        presenter.onSetup = { [weak controller] in
            if let initialModel = initialModel {
                controller?.reload(initialModel)
            }
        }
        window.rootViewController = controller
        window.isHidden = false
        controller.loadViewIfNeeded()
        layout()
    }

    deinit {
        window.isHidden = true
        window.rootViewController = nil
    }

    var table: UITableView {
        view.rootView.tableView
    }

    var buttonTitle: String? {
        view.rootView.proceedButton.imageWithTitleView?.title
    }

    func layout() {
        window.layoutIfNeeded()
        view.view.layoutIfNeeded()
        table.layoutIfNeeded()
    }

    func show(
        _ model: CustomValidatorListViewModel = CustomValidatorControllerFixture.model(),
        at indexes: [Int]? = nil
    ) {
        UIView.performWithoutAnimation { view.reload(model, at: indexes) }
        layout()
    }

    func visibleCell(row: Int = 0, section: Int = 0) throws -> CustomValidatorCell {
        let index = IndexPath(row: row, section: section)
        table.scrollToRow(at: index, at: .middle, animated: false)
        table.layoutIfNeeded()
        let cell = try XCTUnwrap(table.cellForRow(at: index) as? CustomValidatorCell)
        XCTAssertEqual(table.indexPath(for: cell), index)
        return cell
    }

    static func imageData(_ image: UIImage?) throws -> Data {
        try XCTUnwrap(try XCTUnwrap(image).pngData())
    }

    static func cell(
        _ address: String = "account-1", name: String? = "Alice", selected: Bool = false,
        warning: Bool = false, error: Bool = false, auxiliary: String? = "123.000 DOT"
    ) -> CustomValidatorCellViewModel {
        .init(
            icon: nil, name: name, address: address,
            detailsAttributedString: NSAttributedString(string: "APR 14.25%"), auxDetails: auxiliary,
            shouldShowWarning: warning, shouldShowError: error, isSelected: selected
        )
    }

    static func section(
        _ cells: [CustomValidatorCellViewModel], title: String = "Elected"
    ) -> CustomValidatorListSectionViewModel {
        .init(title: title, cells: cells, icon: UIImage())
    }

    static func model(
        sections: [CustomValidatorListSectionViewModel] =
            [CustomValidatorControllerFixture.section([CustomValidatorControllerFixture.cell()])],
        selected: Int = 1, limit: Int? = 16, proceedTitle: String? = nil, title: String = "Select validators"
    ) -> CustomValidatorListViewModel {
        .init(
            headerViewModel: .init(title: "Available validators", subtitle: "1 of 100"), sections: sections,
            selectedValidatorsCount: selected, selectedValidatorsLimit: limit,
            proceedButtonTitle: proceedTitle, title: title
        )
    }
}

final class CustomValidatorControllerProbe: CustomValidatorListPresenterProtocol {
    var onSetup: (() -> Void)?
    var setups = 0
    var filters = 0
    var proceeds = 0
    var selections: [String] = []
    var details: [String] = []
    var searches: [String?] = []
    func setup() {
        setups += 1; onSetup?()
    }

    func presentFilter() {
        filters += 1
    }

    func proceed() {
        proceeds += 1
    }

    func changeValidatorSelection(address: String) {
        selections.append(address)
    }

    func didSelectValidator(address: String) {
        details.append(address)
    }

    func searchTextDidChange(_ text: String?) {
        searches.append(text)
    }

    func fillWithRecommended() {}
    func clearFilter() {}
    func deselectAll() {}
    func presentSearch() {}
    func changeIdentityFilterValue() {}
    func changeMinBondFilterValue() {}
    func didRemove(validatorAddress _: AccountAddress) {}
    func didRemove(_: SelectedValidatorInfo) {}
}
