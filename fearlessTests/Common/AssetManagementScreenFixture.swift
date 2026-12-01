import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AssetManagementScreenFixture {
    let output = AssetManagementScreenOutput()
    let screen: AssetManagementViewController

    init() throws {
        screen = AssetManagementViewController(
            output: output,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
        screen.loadViewIfNeeded()
        screen.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        screen.view.layoutIfNeeded()
    }

    static func cell(hidden: Bool = false, grouped: Bool = false, loading: Bool = false,
                     image: ImageViewModelProtocol? = nil) -> AssetManagementTableCellViewModel {
        AssetManagementTableCellViewModel(
            chainAsset: SendPresenterFixture.chainAsset(chainId: "screen-test", symbol: "UNIT", precision: 2),
            assetImage: image, assetName: "UNIT", chainName: "Test network",
            balance: BalanceViewModel(amount: "17 UNIT", price: "$34"), decimalPrice: 2,
            hidden: hidden, hasGroup: grouped, isLoadingBalance: loading
        )
    }

    static func section(grouped: Bool = true, expanded: Bool = true,
                        cells: [AssetManagementTableCellViewModel]? = nil,
                        image: ImageViewModelProtocol? = nil) -> AssetManagementTableSection {
        AssetManagementTableSection(
            hasView: grouped, assetImage: image, assetName: "UNIT group", assetCount: "2 assets",
            isExpanded: expanded, cells: cells ?? [cell(), cell(hidden: true)], isAllDisabled: false,
            totalBalance: 17, totalFiatBalance: 34, rank: 0
        )
    }

    static func model(_ sections: [AssetManagementTableSection], filter: String = "All networks",
                      addHidden: Bool = true) -> AssetManagementViewModel {
        AssetManagementViewModel(list: sections, filterButtonTitle: filter,
                                 addAssetButtonIsHidden: addHidden, dispayedChainAssets: [])
    }

    func bind(_ sections: [AssetManagementTableSection], filter: String = "All networks",
              addHidden: Bool = true) {
        screen.didReceive(viewModel: Self.model(sections, filter: filter, addHidden: addHidden))
    }
}

final class AssetManagementScreenOutput: AssetManagementViewOutput {
    func didSelectVisibilityFilter(_: ManageAssetsFilter) {}
    func didToggleGroup(on _: Int, viewModel _: AssetManagementViewModel) {}
    func didResetToAutomatic(at _: IndexPath, viewModel _: AssetManagementViewModel) {}
    func didTapResetOrder() {}

    weak var loadedView: AssetManagementViewInput?
    var events: [String] = []
    var searches: [String?] = []
    var selections: [(IndexPath, AssetManagementViewModel)] = []
    var sections: [(Int, AssetManagementViewModel)] = []
    func didLoad(view: AssetManagementViewInput) { loadedView = view; events.append("load") }
    func doneButtonDidTapped() { events.append("done") }
    func searchTextDidChanged(_ text: String?) { searches.append(text) }
    func allNetworkButtonDidTapped() { events.append("networks") }
    func didSelectRow(at indexPath: IndexPath, viewModel: AssetManagementViewModel) {
        selections.append((indexPath, viewModel))
    }
    func didTap(on section: Int, viewModel: AssetManagementViewModel) { sections.append((section, viewModel)) }
    func didPullToRefresh() { events.append("refresh") }
}
