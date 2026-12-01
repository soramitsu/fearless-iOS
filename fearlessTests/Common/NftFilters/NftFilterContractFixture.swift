import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class NftFilterContractOutput: NftFiltersModuleOutput, NftFiltersInteractorOutputProtocol {
    var received: [[FilterSet]] = []
    var applied: [[FilterSet]] = []
    func didReceive(filters: [FilterSet]) {
        received.append(filters)
    }

    func didFinishWithFilters(filters: [FilterSet]) {
        applied.append(filters)
    }
}

final class NftFilterContractRouter: NftFiltersRouterProtocol {
    var closed: [ObjectIdentifier] = []
    func close(view: ControllerBackedProtocol?) {
        if let controller = view?.controller {
            closed.append(ObjectIdentifier(controller))
        }
    }
}

struct NftFilterNonSwitchItem: BaseFilterItem {
    let id = "informational"
    let title = "Information"
    mutating func reset() {}
}

@MainActor
struct NftFilterContractFixture {
    let output: NftFilterContractOutput
    let router: NftFilterContractRouter
    let interactor: NftFiltersInteractor
    let presenter: NftFiltersPresenter
    let view: NftFiltersViewController
    let locale: LocalizationManager

    init(filters: [FilterSet]? = nil, load: Bool = true) throws {
        let output = NftFilterContractOutput()
        let router = NftFilterContractRouter()
        let interactor = NftFiltersInteractor(filters: filters ?? Self.filters())
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = NftFiltersPresenter(
            interactor: interactor, router: router, viewModelFactory: NftFiltersViewModelFactory(),
            moduleOutput: output, localizationManager: locale
        )
        let view = NftFiltersViewController(presenter: presenter)
        self.output = output
        self.router = router
        self.interactor = interactor
        self.presenter = presenter
        self.view = view
        self.locale = locale
        presenter.view = view
        interactor.presenter = presenter
        if load {
            view.loadViewIfNeeded()
        }
    }

    static func filters() -> [FilterSet] {
        [FilterSet(title: "Collection visibility", items: [
            NftCollectionFilter(type: .spam, selected: true),
            NftCollectionFilter(type: .airdrop, selected: false)
        ])]
    }

    static func selections(_ filters: [FilterSet]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: filters.flatMap(\.items).compactMap {
            guard let item = $0 as? NftCollectionFilter else { return nil }
            return (item.id, item.selected)
        })
    }

    func cell(row: Int, section: Int = 0) throws -> SwitchFilterTableCell {
        try XCTUnwrap(view.tableView(
            view.rootView.tableView, cellForRowAt: IndexPath(row: row, section: section)
        ) as? SwitchFilterTableCell)
    }

    func toggle(row: Int, on enabled: Bool) throws {
        let cell = try cell(row: row)
        cell.filterValueSwitch.isOn = enabled
        cell.filterValueSwitch.sendActions(for: .valueChanged)
    }

    func appliedSelection() throws -> [String: Bool] {
        interactor.applyFilters()
        return try Self.selections(XCTUnwrap(output.applied.last))
    }
}
