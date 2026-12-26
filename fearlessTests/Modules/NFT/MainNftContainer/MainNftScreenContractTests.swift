import SoraUI
import UIKit
import XCTest
@testable import fearless

final class MainNftScreenContractTests: XCTestCase {
    func testLoadingBindsOutputOnceWithoutSelectingOrRefreshing() throws {
        let f = try MainNftScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.output.view === f.screen)
        XCTAssertTrue(f.output.selected.isEmpty)
        XCTAssertEqual(f.output.refreshes, 0)
    }

    func testUnresolvedModelsShowSkeletonRowsInBothPresentations() throws {
        let f = try MainNftScreenFixture()
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 1)
        XCTAssertEqual(f.screen.numberOfSections(in: f.grid), 1)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 10)
        XCTAssertEqual(f.screen.collectionView(f.grid, numberOfItemsInSection: 0), 10)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertNil(f.screen.tableView(f.table, titleForHeaderInSection: 0))
    }

    func testNetworkSectionsKeepTheirOwnRowsAcrossBothPresentations() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 2)
        XCTAssertEqual(f.screen.numberOfSections(in: f.grid), 2)
        for (section, count) in [(0, 2), (1, 1), (2, 0)] {
            XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: section), count)
            XCTAssertEqual(f.screen.collectionView(f.grid, numberOfItemsInSection: section), count)
        }
        XCTAssertEqual(f.screen.tableView(f.table, titleForHeaderInSection: 0), "Network one")
        XCTAssertEqual(f.screen.tableView(f.table, titleForHeaderInSection: 1), "Network two")
        XCTAssertNil(f.screen.tableView(f.table, titleForHeaderInSection: 2))
    }

    func testEmptyResultsReplaceSkeletonsWithEmptyState() throws {
        let f = try MainNftScreenFixture()
        f.bind([])
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 0)
        XCTAssertEqual(f.screen.numberOfSections(in: f.grid), 0)
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        XCTAssertEqual(f.layout.emptyViewContainer.subviews.count, 1)
        let view = try XCTUnwrap(f.layout.emptyViewContainer.subviews.first as? EmptyView)
        XCTAssertEqual(view.title, R.string.localizable.emptyViewTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(view.text, R.string.localizable.nftListEmptyMessage(preferredLanguages: ["en"]))
    }

    func testSeveralEmptyNetworksStillShowOneEmptyState() throws {
        let f = try MainNftScreenFixture()
        f.bind([NftNetworkSectionModel(chainId: "one", networkTitle: "First", items: []),
                NftNetworkSectionModel(chainId: "two", networkTitle: "Second", items: [])])
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        XCTAssertEqual(f.layout.emptyViewContainer.subviews.count, 1)
        f.bind([])
        XCTAssertEqual(f.layout.emptyViewContainer.subviews.count, 1)
    }

    func testOnePopulatedNetworkRemovesEmptyState() throws {
        let f = try MainNftScreenFixture()
        f.bind([])
        f.bind([NftNetworkSectionModel(chainId: "empty", networkTitle: "Empty", items: []), f.models()[0]])
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.layout.emptyViewContainer.subviews.isEmpty)
    }

    func testExplicitLoadingUpdateClearsPreviousEmptyState() throws {
        let f = try MainNftScreenFixture()
        f.bind([])
        f.bind(nil)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.layout.emptyViewContainer.subviews.isEmpty)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 10)
    }

    func testPullingTableRefreshRemovesPreviousEmptyOverlay() throws {
        let f = try MainNftScreenFixture()
        f.bind([])
        try f.tableRefresh().sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.refreshes, 1)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.layout.emptyViewContainer.subviews.isEmpty)
    }

    func testPullingGridRefreshRemovesPreviousEmptyOverlay() throws {
        let f = try MainNftScreenFixture()
        f.bind([])
        try f.gridRefresh().sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.refreshes, 1)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        XCTAssertTrue(f.layout.emptyViewContainer.subviews.isEmpty)
    }

    func testRefreshClearsOldSelectionModelsAndEndsBothSpinners() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        try f.tableRefresh().beginRefreshing()
        try f.gridRefresh().beginRefreshing()
        try f.tableRefresh().sendActions(for: .valueChanged)
        XCTAssertFalse(try f.tableRefresh().isRefreshing)
        XCTAssertFalse(try f.gridRefresh().isRefreshing)
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 1)
        XCTAssertEqual(f.screen.collectionView(f.grid, numberOfItemsInSection: 0), 10)
        f.screen.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        f.screen.collectionView(f.grid, didSelectItemAt: IndexPath(item: 0, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testNativeTableButtonUpdatesAppearanceAndForwardsOneIntent() throws {
        let f = try MainNftScreenFixture()
        f.layout.nftContentControl.tableButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.tables, 1)
        XCTAssertEqual(f.output.collections, 0)
        XCTAssertFalse(f.table.isHidden)
        XCTAssertTrue(f.grid.isHidden)
    }

    func testNativeGridButtonUpdatesAppearanceAndForwardsOneIntent() throws {
        let f = try MainNftScreenFixture()
        f.screen.didReceive(appearance: .table)
        f.layout.nftContentControl.collectionButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.collections, 1)
        XCTAssertEqual(f.output.tables, 0)
        XCTAssertFalse(f.grid.isHidden)
        XCTAssertTrue(f.table.isHidden)
    }

    func testProgrammaticAppearanceChangesDoNotEchoUserIntents() throws {
        let f = try MainNftScreenFixture()
        f.screen.didReceive(appearance: .table)
        f.screen.didReceive(appearance: .collection)
        XCTAssertEqual(f.output.tables, 0)
        XCTAssertEqual(f.output.collections, 0)
        XCTAssertFalse(f.grid.isHidden)
        XCTAssertTrue(f.table.isHidden)
    }

    func testNativeFilterButtonDoesNotRefreshOrChangeAppearance() throws {
        let f = try MainNftScreenFixture()
        f.screen.didReceive(appearance: .table)
        f.layout.nftContentControl.filterButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.filters, 1)
        XCTAssertEqual(f.output.refreshes, 0)
        XCTAssertFalse(f.table.isHidden)
    }

    func testTableSelectionUsesBothNetworkAndRowIdentity() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.screen.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 1))
        f.screen.tableView(f.table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(f.output.selected.map(\.address), ["collection-Gamma", "collection-Beta"])
        XCTAssertEqual(f.output.selected.map(\.chain.chainId), ["screen-two", "screen-one"])
    }

    func testGridSelectionUsesBothNetworkAndItemIdentity() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.screen.collectionView(f.grid, didSelectItemAt: IndexPath(item: 1, section: 0))
        f.screen.collectionView(f.grid, didSelectItemAt: IndexPath(item: 0, section: 1))
        XCTAssertEqual(f.output.selected.map(\.address), ["collection-Beta", "collection-Gamma"])
        XCTAssertEqual(f.output.selected.map(\.chain.chainId), ["screen-one", "screen-two"])
    }

    func testStaleSelectionsOutsideCurrentModelsAreIgnored() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        for index in [IndexPath(row: 4, section: 0), IndexPath(row: 0, section: 9)] {
            f.screen.tableView(f.table, didSelectRowAt: index)
            f.screen.collectionView(f.grid, didSelectItemAt: index)
        }
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testVisibleTableCellsBindTheirCurrentNamesAndCounts() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.show(.table)
        let cell = try XCTUnwrap(f.table.cellForRow(at: IndexPath(row: 0, section: 0)) as? NftListCell)
        XCTAssertEqual(cell.collectionNameLabel.text, "Alpha")
        XCTAssertEqual(cell.chainLabel.text, "Network one")
        XCTAssertEqual(cell.nftCountLabel.text, R.string.localizable.nftsCollectionCount(2, 5, preferredLanguages: ["en"]))
        XCTAssertEqual(cell.collectionNameLabel.alpha, 1)
        XCTAssertNotNil(cell.nftImageView.image)
    }

    func testVisibleGridCellsBindTheirCurrentNamesAndCounts() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.show(.collection)
        let cell = try XCTUnwrap(f.grid.cellForItem(at: IndexPath(item: 1, section: 0)) as? NftCollectionCell)
        XCTAssertEqual(cell.collectionNameLabel.text, "Beta")
        XCTAssertEqual(cell.chainNameLabel.text, "Network one")
        XCTAssertEqual(cell.nftCountLabel.text, "2/5")
        XCTAssertEqual(cell.collectionNameLabel.alpha, 1)
        XCTAssertNotNil(cell.imageView.image)
    }

    func testTableWillDisplayLoadingCancelsPreviousImageBinding() throws {
        let f = try MainNftScreenFixture()
        let image = NftCellImageProbe()
        let cell = NftListCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: f.model("Old", image: image))
        XCTAssertEqual(image.loads.count, 1)
        f.screen.tableView(f.table, willDisplay: cell, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.nftImageView)])
        XCTAssertEqual(cell.collectionNameLabel.alpha, 0)
        cell.didDisappearSkeleton()
    }

    func testGridWillDisplayLoadingCancelsPreviousImageBinding() throws {
        let f = try MainNftScreenFixture()
        let image = NftCellImageProbe()
        let cell = NftCollectionCell(frame: .zero)
        cell.bind(cellModel: f.model("Old", image: image))
        XCTAssertEqual(image.loads.count, 1)
        f.screen.collectionView(f.grid, willDisplay: cell, forItemAt: IndexPath(item: 0, section: 0))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertEqual(cell.collectionNameLabel.alpha, 0)
        cell.didDisappearSkeleton()
    }

    func testUnknownCellTypesDoNotSendSelectionOrRefreshActions() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.screen.tableView(f.table, willDisplay: UITableViewCell(), forRowAt: IndexPath(row: 0, section: 0))
        f.screen.collectionView(f.grid, willDisplay: UICollectionViewCell(frame: .zero), forItemAt: IndexPath(item: 0, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
        XCTAssertEqual(f.output.refreshes, 0)
    }

    func testNativeGridHeaderDisplaysAndClearsNetworkName() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.show(.collection)
        let header = try XCTUnwrap(f.grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0)) as? NftNetworkCollectionHeader)
        let label = try XCTUnwrap(header.subviews.compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(label.text, "Network one")
        header.bind(title: nil)
        XCTAssertNil(label.text)
    }

    func testGridHeaderSpaceDependsOnKnownNetworkSection() throws {
        let f = try MainNftScreenFixture()
        let layout = f.grid.collectionViewLayout
        XCTAssertEqual(f.screen.collectionView(f.grid, layout: layout, referenceSizeForHeaderInSection: 0), .zero)
        f.bind(f.models())
        XCTAssertEqual(f.screen.collectionView(f.grid, layout: layout, referenceSizeForHeaderInSection: 1), CGSize(width: 1, height: 38))
        XCTAssertEqual(f.screen.collectionView(f.grid, layout: layout, referenceSizeForHeaderInSection: 2), .zero)
    }

    func testTwoGridColumnsFitAfterInsetsAndInteritemSpacing() throws {
        let f = try MainNftScreenFixture()
        f.bind(f.models())
        f.show(.collection)
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 20
        layout.sectionInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 28)
        f.grid.setCollectionViewLayout(layout, animated: false)
        f.grid.layoutIfNeeded()
        let size = f.screen.collectionView(f.grid, layout: layout, sizeForItemAt: IndexPath(item: 0, section: 0))
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertEqual(size.width * 2 + 20 + 12 + 28, f.grid.bounds.width, accuracy: 0.5)
        XCTAssertEqual(size.height, 233)
    }

    func testLocalizationBeforeLoadDoesNotLoadOrNotifyOutput() throws {
        let f = try MainNftScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded)
        XCTAssertEqual(f.output.loads, 0)
    }
}
