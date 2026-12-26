import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftListCellContractTests: XCTestCase {
    private let rowHeight: CGFloat = 64 + UIConstants.bigOffset * 2 + UIConstants.minimalOffset * 2

    private func cell() -> NftListCell {
        let cell = NftListCell(style: .default, reuseIdentifier: "contract")
        cell.frame = CGRect(x: 0, y: 0, width: 390, height: rowHeight)
        cell.layoutIfNeeded()
        return cell
    }

    func testBindingDisplaysIdentityLocalizedCountAndFallbackImage() {
        let cell = cell()
        let model = NftCellContractModels.list()
        cell.bind(viewModel: model)
        XCTAssertEqual(cell.chainLabel.text, "Displayed chain")
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection A")
        XCTAssertEqual(cell.nftCountLabel.text, R.string.localizable.nftsCollectionCount(2, 10, preferredLanguages: ["en"]))
        XCTAssertFalse(cell.nftCountLabel.isHidden)
        XCTAssertNotNil(cell.nftImageView.image)
    }

    func testMissingEitherCountHidesPreviousCountAndZeroCountRemainsVisible() {
        let cell = cell()
        cell.bind(viewModel: NftCellContractModels.list())
        cell.bind(viewModel: NftCellContractModels.list(current: nil))
        XCTAssertTrue(cell.nftCountLabel.isHidden)
        cell.bind(viewModel: NftCellContractModels.list(available: nil))
        XCTAssertTrue(cell.nftCountLabel.isHidden)
        cell.bind(viewModel: NftCellContractModels.list(current: 0, available: 0))
        XCTAssertFalse(cell.nftCountLabel.isHidden)
        XCTAssertEqual(cell.nftCountLabel.text, R.string.localizable.nftsCollectionCount(0, 0, preferredLanguages: ["en"]))
    }

    func testImageRequestUsesTheDisplayedThumbnailGeometry() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(viewModel: NftCellContractModels.list(image: image))
        XCTAssertEqual(image.loads.count, 1)
        XCTAssertEqual(image.loads.first?.size, CGSize(width: 64, height: 64))
        XCTAssertEqual(image.loads.first?.radius, 8)
        XCTAssertEqual(image.loads.first?.animated, true)
        let bitmap = NftCellContractModels.image(.red)
        image.complete(with: bitmap)
        XCTAssertTrue(cell.nftImageView.image === bitmap)
    }

    func testLoadingHidesOldContentsAndBindingRestoresNewContents() {
        let cell = cell()
        cell.bind(viewModel: NftCellContractModels.list())
        let normalViews = cell.subviews.count
        cell.bind(viewModel: nil)
        XCTAssertEqual(cell.chainLabel.alpha, 0)
        XCTAssertEqual(cell.collectionNameLabel.alpha, 0)
        XCTAssertEqual(cell.nftCountLabel.alpha, 0)
        XCTAssertEqual(cell.nftImageView.alpha, 0)
        XCTAssertEqual(cell.subviews.count, normalViews + 1)
        cell.bind(viewModel: NftCellContractModels.list(name: "Collection B"))
        XCTAssertEqual(cell.subviews.count, normalViews)
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection B")
        XCTAssertEqual(cell.chainLabel.alpha, 1)
        XCTAssertEqual(cell.nftImageView.alpha, 1)
        XCTAssertEqual(cell.collectionNameLabel.alpha, 1)
        XCTAssertEqual(cell.nftCountLabel.alpha, 1)
    }

    func testRepeatedLoadingDoesNotAccumulateOverlaysAndResizeTracksTheCell() {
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
        cell.frame.size.width = 430
        cell.didUpdateSkeletonLayout()
        XCTAssertEqual(cell.subviews.count, count)
        XCTAssertEqual(cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) }?.frame.size, cell.frame.size)
        cell.stopLoadingIfNeeded()
        cell.stopLoadingIfNeeded()
        XCTAssertEqual(cell.subviews.count, count - 1)
    }

    func testLoadingBeforeLayoutAcquiresItsSizeAndThenRestoresContent() {
        let cell = NftListCell(style: .default, reuseIdentifier: nil)
        cell.frame = .zero
        let initialViews = Set(cell.subviews.map(ObjectIdentifier.init))
        cell.bind(viewModel: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 390, height: rowHeight)
        cell.didUpdateSkeletonLayout()
        XCTAssertEqual(cell.subviews.first { !initialViews.contains(ObjectIdentifier($0)) }?.frame.size, cell.frame.size)
        cell.bind(viewModel: NftCellContractModels.list())
        XCTAssertEqual(cell.chainLabel.alpha, 1)
        XCTAssertEqual(cell.collectionNameLabel.text, "Collection A")
    }

    func testReuseCancelsPendingImageAndClearsItsDisplay() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(viewModel: NftCellContractModels.list(image: image))
        cell.prepareForReuse()
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.nftImageView)])
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertNil(cell.nftImageView.image)
    }

    func testRebindingToFallbackRetiresTheOldImageRequest() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(viewModel: NftCellContractModels.list(image: image))
        cell.bind(viewModel: NftCellContractModels.list(name: "Collection B"))
        let fallback = cell.nftImageView.image?.pngData()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.nftImageView)])
        XCTAssertEqual(cell.nftImageView.image?.pngData(), fallback)
    }

    func testLoadingRetiresAnImageRequestFromThePreviousCollection() {
        let cell = cell()
        let image = NftCellImageProbe()
        cell.bind(viewModel: NftCellContractModels.list(image: image))
        cell.bind(viewModel: nil)
        cell.bind(viewModel: NftCellContractModels.list(name: "Collection B"))
        let fallback = cell.nftImageView.image?.pngData()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.nftImageView)])
        XCTAssertEqual(cell.nftImageView.image?.pngData(), fallback)
    }

    func testTextStackStaysWithinTheCollectionCardAtCompactAndWideWidths() {
        let cell = cell()
        cell.bind(viewModel: NftCellContractModels.list(name: "A collection title that needs the available width"))
        for width: CGFloat in [320, 430] {
            cell.frame.size.width = width
            cell.setNeedsLayout()
            cell.layoutIfNeeded()
            XCTAssertGreaterThan(cell.stackView.bounds.width, 0)
            XCTAssertLessThanOrEqual(cell.stackView.frame.maxX, cell.cardView.bounds.maxX)
            XCTAssertGreaterThanOrEqual(cell.stackView.frame.minX, cell.nftImageView.frame.maxX)
        }
    }
}
