import SSFModels
import XCTest
@testable import fearless

final class CrossChainRouteContractTests: XCTestCase {
    func testSetupRegistersCurrentOrigin() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.presenter.didSetup()
        XCTAssertEqual(
            fixture.interactor.origins.last.flatMap { $0 }?.chainAssetId,
            fixture.origin.chainAssetId
        )
        XCTAssertEqual(fixture.view.origin?.chainName, fixture.origin.chain.name)
    }

    func testOriginPickerIncludesOnlyReviewedAssetIdentity() throws {
        let fixture = try CrossChainPresenterFixture()
        fixture.presenter
            .didReceiveOrigin(chainAssets: [fixture.native, fixture.origin, fixture.foreignAsset()])
        fixture.presenter.didTapSelectAsset()
        XCTAssertEqual(fixture.router.assets?.map(\.chainAssetId), [fixture.origin.chainAssetId])
        XCTAssertEqual(fixture.router.selectedAsset, fixture.origin.asset.id)
    }

    func testDestinationPickerFiltersOriginAndUnreviewedChainsAndDuplicates() throws {
        let fixture = try CrossChainPresenterFixture()
        let allowed = ChainAsset(chain: fixture.destination, asset: fixture.origin.asset)
        fixture.presenter
            .didReceiveAvailableDestChainAssets([fixture.origin, allowed, fixture.foreignAsset(), allowed])
        fixture.presenter.didTapSelectDestNetwoek()
        XCTAssertEqual(fixture.router.networks?.map(\.chainId), [fixture.destination.chainId])
    }

    func testUnreviewedOriginSelectionCannotChangeCurrentOrigin() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        let count = fixture.interactor.origins.count
        fixture.presenter.assetSelection(didCompleteWith: fixture.foreignAsset(), contextTag: nil)
        XCTAssertEqual(fixture.interactor.origins.count, count)
        fixture.presenter.didTapHistoryButton()
        XCTAssertEqual(fixture.router.histories.last?.chainAssetId, fixture.origin.chainAssetId)
    }

    func testUnreviewedDestinationSelectionCannotReplaceCurrentRoute() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.chainSelection(
            view: fixture.picker,
            didCompleteWith: fixture.foreignAsset().chain,
            contextTag: nil
        )
        XCTAssertEqual(fixture.view.destination?.chainName, fixture.destination.name)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(
            fixture.router.confirmations.first?.destChainModel.chainId,
            fixture.destination.chainId
        )
    }

    func testCancelledDestinationPickerPreservesCurrentRoute() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.chainSelection(view: fixture.picker, didCompleteWith: nil, contextTag: nil)
        fixture.presenter.didTapContinueButton(); XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testDestinationSelectionEstimatesExactOriginAndDestination() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.chooseDestination()
        XCTAssertEqual(fixture.interactor.estimates.last?.origin.chainAssetId, fixture.origin.chainAssetId)
        XCTAssertEqual(fixture.interactor.estimates.last?.destination.chainId, fixture.destination.chainId)
        XCTAssertEqual(fixture.interactor.estimates.last?.amount, 1)
    }

    func testSelectingDestinationClearsPreviousFees() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(); fixture.chooseDestination()
        XCTAssertNil(fixture.view.originFee); XCTAssertNil(fixture.view.destinationFee)
        XCTAssertEqual(fixture.view.loading.last, true)
    }
}
