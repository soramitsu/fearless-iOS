import Kingfisher
import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftCellKingfisherRetirementTests: XCTestCase {
    private func bytes() throws -> Data {
        try XCTUnwrap(NftCellContractModels.image(.red).pngData())
    }

    private func assertRetired(
        _ result: Result<RetrieveImageResult, KingfisherError>?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error)? = result else {
            XCTFail("Expected the completed old request to be rejected as no longer current", file: file, line: line)
            return
        }
        XCTAssertTrue(error.isNotCurrentTask, file: file, line: line)
    }

    func testCurrentHeaderReceivesTheRealProviderImageWhenItIsNotRetired() async throws {
        let done = expectation(description: "actual Kingfisher result")
        var result: Result<RetrieveImageResult, KingfisherError>?
        let image = NftCellKingfisherProbe { result = $0; done.fulfill() }
        let cell = NftHeaderCell(frame: .zero)
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: image, title: "Current"))
        try image.queueCompletedResult(bytes())
        XCTAssertNil(result)
        await fulfillment(of: [done], timeout: 3)
        let loaded = try XCTUnwrap(result).get()
        XCTAssertTrue(cell.imageView.image === loaded.image)
        XCTAssertEqual(image.cancellationCount, 0)
    }

    func testListFallbackRejectsAnAlreadyCompletedKingfisherResultQueuedForMain() async throws {
        let done = expectation(description: "retired list result")
        var result: Result<RetrieveImageResult, KingfisherError>?
        let image = NftCellKingfisherProbe { result = $0; done.fulfill() }
        let cell = NftListCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: NftCellContractModels.list(image: image))
        try image.queueCompletedResult(bytes())
        XCTAssertNil(result)
        cell.bind(viewModel: NftCellContractModels.list(name: "New collection"))
        let fallback = try XCTUnwrap(cell.nftImageView.image?.pngData())
        await fulfillment(of: [done], timeout: 3)
        assertRetired(result)
        XCTAssertEqual(image.cancellationCount, 1)
        XCTAssertEqual(cell.nftImageView.image?.pngData(), fallback)
        XCTAssertEqual(cell.collectionNameLabel.text, "New collection")
    }

    func testGridLoadingThenFallbackRejectsAnAlreadyQueuedProviderImage() async throws {
        let done = expectation(description: "retired grid result")
        var result: Result<RetrieveImageResult, KingfisherError>?
        let image = NftCellKingfisherProbe { result = $0; done.fulfill() }
        let cell = NftCollectionCell(frame: CGRect(x: 0, y: 0, width: 172, height: 250))
        cell.bind(cellModel: NftCellContractModels.list(image: image))
        try image.queueCompletedResult(bytes())
        XCTAssertNil(result)
        cell.bind(cellModel: nil)
        cell.bind(cellModel: NftCellContractModels.list(name: "Replacement"))
        let fallback = try XCTUnwrap(cell.imageView.image?.pngData())
        await fulfillment(of: [done], timeout: 3)
        assertRetired(result)
        XCTAssertEqual(image.cancellationCount, 1)
        XCTAssertEqual(cell.imageView.image?.pngData(), fallback)
        XCTAssertEqual(cell.imageView.alpha, 1)
    }

    func testHeaderReuseRejectsAnAlreadyCompletedProviderImage() async throws {
        let done = expectation(description: "retired header result")
        var result: Result<RetrieveImageResult, KingfisherError>?
        let image = NftCellKingfisherProbe { result = $0; done.fulfill() }
        let cell = NftHeaderCell(frame: .zero)
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: image, title: "Old"))
        try image.queueCompletedResult(bytes())
        XCTAssertNil(result)
        cell.prepareForReuse()
        await fulfillment(of: [done], timeout: 3)
        assertRetired(result)
        XCTAssertEqual(image.cancellationCount, 1)
        XCTAssertNil(cell.imageView.image)
        XCTAssertNil(cell.titleLabel.text)
    }

    func testReplacementHeaderRequestRemainsCurrentWhenTheOldProviderFinishes() async throws {
        let firstDone = expectation(description: "old result")
        let secondDone = expectation(description: "current result")
        var firstResult: Result<RetrieveImageResult, KingfisherError>?
        var secondResult: Result<RetrieveImageResult, KingfisherError>?
        let first = NftCellKingfisherProbe { firstResult = $0; firstDone.fulfill() }
        let second = NftCellKingfisherProbe { secondResult = $0; secondDone.fulfill() }
        let cell = NftHeaderCell(frame: .zero)
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: first, title: "Old"))
        cell.bind(cellModel: NftHeaderCellViewModel(imageViewModel: second, title: "Current"))
        try second.queueCompletedResult(bytes())
        try first.queueCompletedResult(bytes())
        XCTAssertNil(firstResult)
        XCTAssertNil(secondResult)
        await fulfillment(of: [firstDone, secondDone], timeout: 3)
        assertRetired(firstResult)
        let loaded = try XCTUnwrap(secondResult).get()
        XCTAssertTrue(cell.imageView.image === loaded.image)
        XCTAssertEqual(cell.titleLabel.text, "Current")
    }

    func testTokenReuseRetiresAQueuedImageAndItsPreviousActionTogether() async throws {
        let done = expectation(description: "retired token image")
        var result: Result<RetrieveImageResult, KingfisherError>?
        let image = NftCellKingfisherProbe { result = $0; done.fulfill() }
        let cell = NftCell(frame: .zero)
        let actions = NftCellActionProbe()
        cell.delegate = actions
        cell.bind(cellModel: NftCellContractModels.token())
        // NftCellViewModel has a concrete RemoteImageViewModel. Install an owned
        // provider directly on the public image view instead of adding a seam or
        // calling its network loader; reuse must retire any current image work.
        image.loadImage(on: cell.imageView, targetSize: CGSize(width: 152, height: 152), animated: false)
        try image.queueCompletedResult(bytes())
        XCTAssertNil(result)
        cell.prepareForReuse()
        cell.button.sendActions(for: .touchUpInside)
        await fulfillment(of: [done], timeout: 3)
        assertRetired(result)
        XCTAssertNil(cell.imageView.image)
        XCTAssertTrue(actions.received.isEmpty)
    }
}
