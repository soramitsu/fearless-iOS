import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class SelectAssetPresenterContractTests: XCTestCase {
    func testSetupConnectsInteractorAndBindsSearchOnce() throws {
        let fixture = try SelectAssetContractFixture()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertEqual(fixture.view.bindings.count, 1)
        XCTAssertEqual(fixture.presenter.numberOfItems, 0)
    }

    func testEmptyCatalogPublishesAnEmptyListWithoutWaitingForBalance() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load([], test: self)
        XCTAssertEqual(fixture.presenter.numberOfItems, 0)
    }

    func testSearchMatchesTokenIgnoringCase() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load(
            [SelectAssetContractFixture.asset("DOT"), SelectAssetContractFixture.asset("ETH", chain: "Beta")],
            test: self
        )
        fixture.presenter.searchItem(with: "eth")
        XCTAssertEqual(fixture.symbols(), ["ETH"])
    }

    func testSearchMatchesNetworkNameIgnoringCase() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load(
            [SelectAssetContractFixture.asset("DOT"), SelectAssetContractFixture.asset("ETH", chain: "Beta")],
            test: self
        )
        fixture.presenter.searchItem(with: "beta")
        XCTAssertEqual(fixture.symbols(), ["ETH"])
    }

    func testClearingQueryRestoresAllRows() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load(
            [SelectAssetContractFixture.asset("DOT"), SelectAssetContractFixture.asset("ETH", chain: "Beta")],
            test: self
        )
        fixture.presenter.searchItem(with: "ETH")
        fixture.presenter.searchItem(with: nil)
        XCTAssertEqual(Set(fixture.symbols()), ["DOT", "ETH"])
    }

    func testUnknownSearchShowsNoRows() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load([SelectAssetContractFixture.asset()], test: self)
        fixture.presenter.searchItem(with: "unknown")
        XCTAssertEqual(fixture.presenter.numberOfItems, 0)
    }

    func testSelectionUsesFilteredAssetAndPreservesContext() async throws {
        let fixture = try SelectAssetContractFixture(context: 42)
        let chosen = SelectAssetContractFixture.asset("ETH", chain: "Beta")
        await fixture.load([SelectAssetContractFixture.asset("DOT"), chosen], test: self)
        fixture.presenter.searchItem(with: "ETH")
        fixture.presenter.selectItem(at: 0)
        fixture.presenter.willDisappear()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertEqual(fixture.output.selections.count, 1)
        XCTAssertEqual(fixture.output.selections.first?.0?.chainAssetId, chosen.chainAssetId)
        XCTAssertEqual(fixture.output.selections.first?.1, 42)
    }

    func testSameNameAndSymbolStillSelectsExactSortedAsset() async throws {
        let fixture = try SelectAssetContractFixture()
        let firstAsset = SelectAssetContractFixture.asset(id: "first").asset
        let secondAsset = SelectAssetContractFixture.asset(id: "second").asset
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "Alpha",
            paraId: nil,
            name: "Alpha",
            assets: [firstAsset, secondAsset],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        let first = ChainAsset(chain: chain, asset: firstAsset)
        let second = ChainAsset(chain: chain, asset: secondAsset)
        await fixture.load([first, second], test: self)
        fixture.presenter.selectItem(at: 1)
        fixture.presenter.willDisappear()
        XCTAssertEqual(fixture.output.selections.first?.0?.chainAssetId, second.chainAssetId)
    }

    func testDismissalWithoutSelectionReturnsNilOnce() throws {
        let fixture = try SelectAssetContractFixture()
        fixture.presenter.willDisappear()
        fixture.presenter.willDisappear()
        XCTAssertEqual(fixture.output.selections.count, 1)
        XCTAssertNil(fixture.output.selections.first?.0)
    }

    func testOutOfRangeSelectionDoesNotEmitDuplicateCancellationOnDisappear() throws {
        let fixture = try SelectAssetContractFixture()
        fixture.presenter.selectItem(at: 99)
        fixture.presenter.willDisappear()
        XCTAssertEqual(fixture.output.selections.count, 1)
        XCTAssertNil(fixture.output.selections.first?.0)
    }

    func testRepeatedSelectionCannotDismissTwice() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load([SelectAssetContractFixture.asset()], test: self)
        fixture.presenter.selectItem(at: 0)
        fixture.presenter.selectItem(at: 0)
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testCatalogFailureIsPresentedWithoutInventingRows() throws {
        let fixture = try SelectAssetContractFixture()
        fixture.presenter.didReceiveChainAssets(result: .failure(URLError(.notConnectedToInternet)))
        XCTAssertEqual((fixture.router.errors.first as? URLError)?.code, .notConnectedToInternet)
        XCTAssertEqual(fixture.presenter.numberOfItems, 0)
    }

    func testModuleUpdatePassesExactAssetListToInteractor() throws {
        let fixture = try SelectAssetContractFixture()
        let asset = SelectAssetContractFixture.asset()
        fixture.presenter.update(with: [asset])
        XCTAssertEqual(fixture.interactor.updates.first?.map(\.chainAssetId), [asset.chainAssetId])
    }

    func testBalanceRefreshPreservesActiveSearchQuery() async throws {
        let fixture = try SelectAssetContractFixture()
        let first = SelectAssetContractFixture.asset("DOT")
        let second = SelectAssetContractFixture.asset("ETH", chain: "Beta")
        await fixture.load([first, second], test: self)
        fixture.presenter.searchItem(with: "ETH")
        let reload = expectation(description: "Refreshed balance rows")
        fixture.view.onReload = { reload.fulfill() }
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 25000)), for: first)
        await fulfillment(of: [reload], timeout: 2)
        fixture.view.onReload = nil
        XCTAssertEqual(fixture.symbols(), ["ETH"])
    }

    func testCatalogRefreshPreservesActiveSearchQuery() async throws {
        let fixture = try SelectAssetContractFixture()
        let first = SelectAssetContractFixture.asset("DOT")
        let second = SelectAssetContractFixture.asset("ETH", chain: "Beta")
        await fixture.load([first, second], test: self)
        fixture.presenter.searchItem(with: "ETH")
        let reload = expectation(description: "Refreshed catalog rows")
        fixture.view.onReload = { reload.fulfill() }
        fixture.presenter
            .didReceiveChainAssets(result: .success([first, second, SelectAssetContractFixture.asset("KSM")]))
        await fulfillment(of: [reload], timeout: 2)
        fixture.view.onReload = nil
        XCTAssertEqual(fixture.symbols(), ["ETH"])
    }

    func testLocalizationRefreshPreservesActiveSearchQuery() async throws {
        let fixture = try SelectAssetContractFixture()
        await fixture.load(
            [SelectAssetContractFixture.asset("DOT"), SelectAssetContractFixture.asset("ETH", chain: "Beta")],
            test: self
        )
        fixture.presenter.searchItem(with: "ETH")
        let reload = expectation(description: "Localized rows")
        fixture.view.onReload = { reload.fulfill() }
        fixture.presenter.applyLocalization()
        await fulfillment(of: [reload], timeout: 2)
        fixture.view.onReload = nil
        XCTAssertEqual(fixture.symbols(), ["ETH"])
    }
}

@MainActor
final class NetworkSelectionContractTests: XCTestCase {
    private let alpha = SelectAssetContractFixture.asset("AAA", chain: "Alpha").chain
    private let beta = SelectAssetContractFixture.asset("BBB", chain: "Beta").chain
    private let gamma = SelectAssetContractFixture.asset("CCC", chain: "Gamma").chain
    private let view = NetworkPickerView()
    private let output = NetworkPickerOutput()

    private func makePresenter() throws -> SelectNetworkPresenter {
        try SelectNetworkPresenter(
            viewModelFactory: SelectNetworkViewModelFactory(),
            selectedMetaAccount: AccountGenerator.generateMetaAccount(),
            selectedChainId: nil,
            includingAllNetworks: true,
            searchTextsViewModel: nil,
            contextTag: 42,
            interactor: output,
            router: output,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
    }

    private func picker() throws -> SelectNetworkPresenter {
        let presenter = try makePresenter()
        presenter.didLoad(view: view)
        return presenter
    }

    private func multiplePicker() throws -> MultiSelectNetworksPresenter {
        let presenter = try MultiSelectNetworksPresenter(
            canSelect: true,
            dataSource: [alpha, beta, gamma],
            selectedChains: [alpha.chainId],
            viewModelFactory: MultiSelectNetworksViewModelFactoryImpl(),
            moduleOutput: output,
            interactor: MultiSelectNetworksInteractor(),
            router: MultiSelectNetworksRouter(),
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.didLoad(view: view)
        return presenter
    }

    func testNetworkQuerySurvivesLoadingRefreshAndLocalization() throws {
        let presenter = try picker()
        presenter.searchItem(with: "bet")
        presenter.didReceiveChains(result: .success([alpha, beta]))
        XCTAssertEqual(presenter.numberOfItems, 1)
        presenter.searchItem(with: "BET")
        presenter.applyLocalization()
        XCTAssertEqual(presenter.numberOfItems, 1)
        presenter.didReceiveChains(result: .success([gamma, beta, alpha]))
        XCTAssertEqual(presenter.numberOfItems, 1)
        presenter.selectItem(at: 0)
        presenter.willDisappear()
        XCTAssertEqual(output.completions.count, 1)
        XCTAssertEqual(output.completions.first?.0, beta.chainId)
        XCTAssertEqual(output.completions.first?.1, 42)
    }

    func testAllNetworksCompletesOnceEvenWhenDismissalReenters() throws {
        let presenter = try picker()
        presenter.didReceiveChains(result: .success([alpha]))
        presenter.selectItem(at: 0)
        presenter.willDisappear()
        presenter.selectItem(at: 1)
        XCTAssertEqual(output.completions.count, 1)
        XCTAssertNil(output.completions.first?.0)
        XCTAssertEqual(output.completions.first?.1, 42)
    }

    func testOnlyDismissingThePickerCompletesCancellation() async throws {
        let presenter = try makePresenter()
        let controller = SelectNetworkViewController(
            output: presenter,
            localizationManager: LocalizationManager.shared
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        controller.modalPresentationStyle = .fullScreen
        await withCheckedContinuation { done in
            host.present(controller, animated: false) { done.resume() }
        }
        presenter.didReceiveChains(result: .success([alpha, beta]))
        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        await withCheckedContinuation { done in
            controller.present(cover, animated: false) { done.resume() }
        }
        XCTAssertTrue(output.completions.isEmpty)
        await withCheckedContinuation { done in
            cover.dismiss(animated: false) { done.resume() }
        }
        presenter.searchItem(with: "beta")
        XCTAssertEqual(presenter.numberOfItems, 1)
        XCTAssertTrue(output.completions.isEmpty)

        await withCheckedContinuation { done in
            controller.dismiss(animated: false) { done.resume() }
        }
        XCTAssertEqual(output.completions.count, 1)
        XCTAssertNil(output.completions.first?.0)
        XCTAssertEqual(output.completions.first?.1, 42)
    }

    func testCancellationCompletesOnlyOnce() throws {
        let presenter = try picker()
        presenter.willDisappear()
        presenter.willDisappear()
        XCTAssertEqual(output.completions.count, 1)
        XCTAssertNil(output.completions.first?.0)
    }

    func testStaleNetworkIndexCannotSelectAllNetworks() throws {
        let presenter = try picker()
        presenter.didReceiveChains(result: .success([alpha, beta]))
        presenter.searchItem(with: "  BeTa  ")
        XCTAssertEqual(presenter.numberOfItems, 1)
        presenter.selectItem(at: 2)
        XCTAssertTrue(output.completions.isEmpty)
        presenter.searchItem(with: "  ")
        XCTAssertEqual(presenter.numberOfItems, 3)
    }

    func testSelectAllChangesOnlyVisibleRowsAndKeepsSearchActive() throws {
        let presenter = try multiplePicker()
        presenter.searchTextDidChanged("bet")
        presenter.selectAllDidTapped()
        XCTAssertEqual(view.rows.map(\.chainId), [beta.chainId])
        XCTAssertEqual(view.selected, [beta.chainId])
        presenter.searchTextDidChanged(nil)
        XCTAssertEqual(view.selected, [alpha.chainId, beta.chainId])
        presenter.searchTextDidChanged("  BEt  ")
        presenter.selectAllDidTapped()
        XCTAssertEqual(view.rows.map(\.chainId), [beta.chainId])
        XCTAssertTrue(view.selected.isEmpty)
        presenter.searchTextDidChanged("")
        XCTAssertEqual(view.selected, [alpha.chainId])
    }

    func testDoneReportsVisibleAndHiddenSelectionsInCatalogOrder() throws {
        let presenter = try multiplePicker()
        presenter.searchTextDidChanged("bet")
        presenter.didSelectRow(at: IndexPath(row: 0, section: 0))
        presenter.applyLocalization()
        XCTAssertEqual(view.selected, [beta.chainId])
        presenter.doneButtonDidTapped()
        XCTAssertEqual(output.selection, [alpha.chainId, beta.chainId])
    }

    func testEmptySearchResultsCannotChangeHiddenSelections() throws {
        let presenter = try multiplePicker()
        presenter.searchTextDidChanged("unknown")
        presenter.selectAllDidTapped()
        XCTAssertTrue(view.rows.isEmpty)
        presenter.searchTextDidChanged(nil)
        XCTAssertEqual(view.selected, [alpha.chainId])
    }

    func testAssetQueryIgnoresSurroundingWhitespace() async throws {
        let fixture = try SelectAssetContractFixture()
        let assets = [
            SelectAssetContractFixture.asset("AAA"),
            SelectAssetContractFixture.asset("BBB", chain: "Beta")
        ]
        await fixture.load(assets, test: self)
        fixture.presenter.searchItem(with: "  bBb  ")
        XCTAssertEqual(fixture.symbols(), ["BBB"])
        fixture.presenter.searchItem(with: "  ")
        XCTAssertEqual(fixture.presenter.numberOfItems, 2)
    }
}

private final class NetworkPickerView: UIViewController, SelectNetworkViewInput, MultiSelectNetworksViewInput {
    var rows: [MultiSelectNetworksViewModel.CellModel] = []
    var selected: [String] {
        rows.filter(\.isSelected).map(\.chainId)
    }

    func didReload() {}
    func bind(viewModel _: TextSearchViewModel?) {}
    func didReceive(viewModel: MultiSelectNetworksViewModel) {
        rows = viewModel.cells
    }
}

private final class NetworkPickerOutput: SelectNetworkInteractorInput, SelectNetworkRouterInput,
    MultiSelectNetworksModuleOutput {
    var selection: [ChainModel.Id]?
    var completions: [(String?, Int?)] = []

    func setup(with _: SelectNetworkInteractorOutput) {}
    func complete(on _: SelectNetworkViewInput, selecting chain: ChainModel?, contextTag: Int?) {
        completions.append((chain?.chainId, contextTag))
    }

    func selectedChain(ids: [ChainModel.Id]?) {
        selection = ids
    }

    func present(viewModel _: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {}
    func present(error _: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        true
    }
}
