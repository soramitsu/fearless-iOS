import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftCollectionCellContractTests: XCTestCase {
    private func cell() -> NftCollectionCell {
        let cell = NftCollectionCell(frame: CGRect(x: 0, y: 0, width: 172, height: 250))
        cell.layoutIfNeeded()
        return cell
    }

    func testCollectionBindingDisplaysChainNameTitleAndCount() {
        let cell = cell()
        cell.bind(cellModel: NftCellContractModels.list())
        XCTAssertEqual(cell.chainNameLabel.text, "NFT test chain")
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection A")
        XCTAssertEqual(cell.nftCountLabel.text, "2/10")
        XCTAssertFalse(cell.nftCountLabel.isHidden)
        XCTAssertNotNil(cell.imageView.image)
    }

    func testUnavailableCountsHideOldValuesAndZeroIsStillARealCount() {
        let cell = cell()
        cell.bind(cellModel: NftCellContractModels.list())
        cell.bind(cellModel: NftCellContractModels.list(current: nil))
        XCTAssertTrue(cell.nftCountLabel.isHidden)
        cell.bind(cellModel: NftCellContractModels.list(available: nil))
        XCTAssertTrue(cell.nftCountLabel.isHidden)
        cell.bind(cellModel: NftCellContractModels.list(current: 0, available: 0))
        XCTAssertFalse(cell.nftCountLabel.isHidden)
        XCTAssertEqual(cell.nftCountLabel.text, "0/0")
    }

    func testImageRequestUsesTheGridThumbnailSizeAndSuppliesItsResult() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftCellContractModels.list(image: image))
        XCTAssertEqual(image.loads.count, 1)
        XCTAssertEqual(image.loads.first?.size, CGSize(width: 172, height: 172))
        XCTAssertEqual(image.loads.first?.radius, 0)
        XCTAssertEqual(image.loads.first?.animated, true)
        let bitmap = NftCellContractModels.image(.blue)
        image.complete(with: bitmap)
        XCTAssertTrue(cell.imageView.image === bitmap)
    }

    func testLoadingHidesContentAndAReplacementModelRestoresIt() {
        let cell = cell()
        cell.bind(cellModel: NftCellContractModels.list())
        let count = cell.subviews.count
        cell.bind(cellModel: nil)
        XCTAssertEqual(cell.subviews.count, count + 1)
        XCTAssertEqual(cell.chainNameLabel.alpha, 0)
        XCTAssertEqual(cell.collectionNameLabel.alpha, 0)
        XCTAssertEqual(cell.imageView.alpha, 0)
        XCTAssertEqual(cell.nftCountLabel.alpha, 0)
        cell.bind(cellModel: NftCellContractModels.list(name: "Collection B"))
        XCTAssertEqual(cell.subviews.count, count)
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection B")
        XCTAssertEqual(cell.chainNameLabel.alpha, 1)
        XCTAssertEqual(cell.collectionNameLabel.alpha, 1)
        XCTAssertEqual(cell.imageView.alpha, 1)
        XCTAssertEqual(cell.nftCountLabel.alpha, 1)
    }

    func testRepeatedLoadingAndVisibilityCallbacksKeepOnlyOneSizedOverlay() {
        let cell = cell()
        let initialViews = Set(cell.subviews.map(ObjectIdentifier.init))
        cell.startLoadingIfNeeded()
        let overlay = cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) }
        let count = cell.subviews.count
        cell.startLoadingIfNeeded()
        cell.didDisappearSkeleton()
        cell.didAppearSkeleton()
        cell.didUpdateSkeletonLayout()
        XCTAssertEqual(cell.subviews.count, count)
        XCTAssertTrue(cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) } === overlay)
        cell.frame.size.height = 300
        cell.didUpdateSkeletonLayout()
        XCTAssertEqual(cell.subviews.count, count)
        XCTAssertEqual(cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) }?.frame.size, cell.frame.size)
        cell.stopLoadingIfNeeded()
        cell.stopLoadingIfNeeded()
        XCTAssertEqual(cell.subviews.count, count - 1)
    }

    func testLoadingBeforeTheFirstLayoutRecoversWhenTheCellGetsItsSize() {
        let cell = NftCollectionCell(frame: .zero)
        let initialViews = Set(cell.subviews.map(ObjectIdentifier.init))
        cell.bind(cellModel: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 172, height: 250)
        cell.didUpdateSkeletonLayout()
        XCTAssertEqual(cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) }?.frame.size, cell.frame.size)
        cell.bind(cellModel: NftCellContractModels.list())
        XCTAssertEqual(cell.imageView.alpha, 1)
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection A")
    }

    func testReuseCancelsTheOldImageBeforeAnotherCollectionCanBeDisplayed() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftCellContractModels.list(image: image))
        cell.prepareForReuse()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertNil(cell.imageView.image)
    }

    func testRebindingToFallbackPreventsALateOldImageFromReplacingIt() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftCellContractModels.list(image: image))
        cell.bind(cellModel: NftCellContractModels.list(name: "Collection B"))
        let fallback = cell.imageView.image?.pngData()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertEqual(cell.imageView.image?.pngData(), fallback)
    }

    func testLoadingCancelsThePreviousImageBeforeItCanEscapeIntoTheNextModel() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftCellContractModels.list(image: image))
        cell.bind(cellModel: nil)
        cell.bind(cellModel: NftCellContractModels.list(name: "Collection B"))
        let fallback = cell.imageView.image?.pngData()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertEqual(cell.imageView.image?.pngData(), fallback)
    }
}
