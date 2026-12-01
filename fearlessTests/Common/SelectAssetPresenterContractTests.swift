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
