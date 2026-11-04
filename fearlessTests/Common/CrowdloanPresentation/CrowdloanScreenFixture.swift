import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class CrowdloanScreenFixture {
    let output = CrowdloanScreenPresenter()
    let controller: CrowdloanListViewController
    let source: CrowdloanPresentationFixture
    init(chain: Bool = true) throws {
        source = try CrowdloanPresentationFixture()
        try source.load([CrowdloanPresentationFixture.fund(1), CrowdloanPresentationFixture.fund(2, end: 99)])
        controller = try CrowdloanListViewController(presenter: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 1800)
        if chain {
            try controller.didReceive(chainInfo: XCTUnwrap(source.view.chains.last), wikiCrowdloan: XCTUnwrap(source.view.wikis.last))
        }
        layout()
    }

    var table: UITableView {
        controller.rootView.tableView
    }

    func layout() {
        controller.view.setNeedsLayout(); controller.view.layoutIfNeeded(); table.layoutIfNeeded()
    }

    func loaded(active: Bool = true, completed: Bool = true) throws {
        let real = try source.loaded()
        controller.didReceive(listState: .loaded(viewModel: CrowdloansViewModel(
            tokenSymbol: real.tokenSymbol,
            contributionsCount: nil,
            active: active ? real.active : nil,
            completed: completed ? real.completed : nil
        )))
        layout()
    }

    func cell(_ section: Int, _ row: Int) throws -> UITableViewCell {
        layout()
        return try XCTUnwrap(table.cellForRow(at: IndexPath(row: row, section: section)))
    }
}

final class CrowdloanScreenPresenter: CrowdloanListPresenterProtocol {
    var setups = 0; var online = 0; var offline = 0; var chains = 0; var wiki = 0
    var refreshes: [Bool] = []; var selections: [ParaId] = []
    func setup() {
        setups += 1
    }

    func refresh(shouldReset: Bool) {
        refreshes.append(shouldReset)
    }

    func selectViewModel(_ viewModel: CrowdloanSectionItem<ActiveCrowdloanViewModel>) {
        selections.append(viewModel.paraId)
    }

    func becomeOnline() {
        online += 1
    }

    func putOffline() {
        offline += 1
    }

    func selectChain() {
        chains += 1
    }

    func selectWiki() {
        wiki += 1
    }
}
