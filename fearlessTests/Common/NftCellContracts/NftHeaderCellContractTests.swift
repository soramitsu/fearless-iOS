import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftHeaderCellContractTests: XCTestCase {
    func testHeaderBindingShowsTitleAndFallbackThenClearsAnAbsentTitle() {
        let cell = NftHeaderCell(frame: .zero)
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: nil, title: "Collection header"))
        XCTAssertEqual(cell.titleLabel.text, "Collection header")
        XCTAssertNotNil(cell.imageView.image)
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: nil, title: nil))
        XCTAssertNil(cell.titleLabel.text)
    }

    func testHeaderImageRequestUsesThePublicThumbnailSize() {
        let cell = NftHeaderCell(frame: .zero)
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: image, title: "Collection"))
        XCTAssertEqual(image.loads.count, 1)
        XCTAssertEqual(image.loads.first?.size, CGSize(width: 152, height: 152))
        XCTAssertEqual(image.loads.first?.radius, 0)
        XCTAssertEqual(image.loads.first?.animated, true)
        let bitmap = NftCellContractModels.image(.blue)
        image.complete(with: bitmap)
        XCTAssertTrue(cell.imageView.image === bitmap)
    }

    func testHeaderRebindingRetiresTheOldRequestBeforeUsingTheFallback() {
        let cell = NftHeaderCell(frame: .zero)
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: image, title: "Old"))
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: nil, title: "New"))
        let fallback = cell.imageView.image?.pngData()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertEqual(cell.imageView.image?.pngData(), fallback)
        XCTAssertEqual(cell.titleLabel.text, "New")
    }

    func testHeaderReuseCancelsTheOldRequestAndClearsItsImage() {
        let cell = NftHeaderCell(frame: .zero)
        let image = NftCellImageProbe()
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: image, title: "Old"))
        cell.prepareForReuse()
        image.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertNil(cell.imageView.image)
    }

    func testHeaderSwitchingImageModelsCannotDeliverTheOldImageOverTheNewOne() {
        let cell = NftHeaderCell(frame: .zero)
        let first = NftCellImageProbe()
        let second = NftCellImageProbe()
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: first, title: "Old"))
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: second, title: "New"))
        let bitmap = NftCellContractModels.image(.blue)
        second.complete(with: bitmap)
        first.complete(with: NftCellContractModels.image(.red))
        XCTAssertEqual(first.cancelledTargets, [ObjectIdentifier(cell.imageView)])
        XCTAssertTrue(second.cancelledTargets.isEmpty)
        XCTAssertTrue(cell.imageView.image === bitmap)
    }

    func testHeaderKeepsASquareImageAndPlacesTheTitleBelowIt() {
        let cell = NftHeaderCell(frame: CGRect(x: 0, y: 0, width: 152, height: 210))
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: nil, title: "A multiline collection header"))
        cell.layoutIfNeeded()
        XCTAssertEqual(cell.imageView.frame.width, 152, accuracy: 0.5)
        XCTAssertEqual(cell.imageView.frame.height, 152, accuracy: 0.5)
        XCTAssertGreaterThan(cell.titleLabel.frame.minY, cell.imageView.frame.maxY)
        XCTAssertLessThanOrEqual(cell.titleLabel.frame.maxY, cell.bounds.maxY)
    }
}
