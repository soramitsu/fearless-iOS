import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class ValidatorFilterScreenFixture {
    let output = ValidatorFilterScreenOutput()
    let locale: LocalizationManager
    let screen: ValidatorListFilterViewController
    private var window: UIWindow?

    init(load: Bool = true) throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        screen = ValidatorListFilterViewController(presenter: output, localizationManager: locale)
        output.view = screen
        if load {
            screen.loadViewIfNeeded()
        }
    }

    deinit {
        window?.isHidden = true
        window?.rootViewController = nil
    }

    var layout: ValidatorListFilterViewLayout {
        screen.rootView
    }

    var table: UITableView {
        layout.tableView
    }

    func model(
        filters: Bool = true,
        filterTitle: String = "Exclude validators",
        sortTitle: String = "Order validators",
        filterRows: Int = 2,
        sortRows: Int = 2,
        canApply: Bool = true,
        canReset: Bool = true
    ) -> ValidatorListFilterViewModel {
        func rows(_ count: Int, prefix: String) -> [SelectableViewModel<TitleWithSubtitleViewModel>] {
            (0 ..< count).map { index in
                SelectableViewModel(
                    underlyingViewModel: TitleWithSubtitleViewModel(title: "\(prefix) \(index)", subtitle: "Detail \(index)"),
                    selectable: index == 0
                )
            }
        }
        return ValidatorListFilterViewModel(
            filterModel: filters ? ValidatorListFilterViewModelSection(title: filterTitle, cellViewModels: rows(filterRows, prefix: "Filter")) : nil,
            sortModel: ValidatorListFilterViewModelSection(title: sortTitle, cellViewModels: rows(sortRows, prefix: "Sort")),
            canApply: canApply,
            canReset: canReset
        )
    }

    func bind(_ model: ValidatorListFilterViewModel? = nil) {
        screen.didUpdateViewModel(model ?? self.model())
        screen.view.layoutIfNeeded()
        table.layoutIfNeeded()
    }

    func show() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        table.layoutIfNeeded()
        self.window = window
    }

    func filterCell(_ row: Int) throws -> TitleSubtitleSwitchTableViewCell {
        try XCTUnwrap(table.cellForRow(at: IndexPath(row: row, section: 0)) as? TitleSubtitleSwitchTableViewCell)
    }

    func sortCell(_ row: Int) throws -> ValidatorListFilterSortCell {
        try XCTUnwrap(table.cellForRow(at: IndexPath(row: row, section: 1)) as? ValidatorListFilterSortCell)
    }
}

final class ValidatorFilterScreenOutput: ValidatorListFilterPresenterProtocol {
    weak var view: ValidatorListFilterViewProtocol?
    var setups = 0
    var toggled: [Int] = []
    var selected: [Int] = []
    var applied = 0
    var resets = 0
    func setup() {
        setups += 1
    }

    func toggleFilterItem(at index: Int) {
        toggled.append(index)
    }

    func selectFilterItem(at index: Int) {
        selected.append(index)
    }

    func applyFilter() {
        applied += 1
    }

    func resetFilter() {
        resets += 1
    }

    func applyLocalization() {}
}
