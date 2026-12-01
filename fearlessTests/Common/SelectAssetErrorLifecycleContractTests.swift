import XCTest
@testable import fearless

@MainActor
final class SelectAssetErrorLifecycleContractTests: XCTestCase {
    func testCatalogFailureAfterCloseDoesNotPresentIntoDismissedScreen() throws {
        let fixture = try SelectAssetContractFixture()
        fixture.presenter.willDisappear()
        fixture.presenter.didReceiveChainAssets(result: .failure(URLError(.notConnectedToInternet)))
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testBalanceFailureWhileDismissingDoesNotPresentError() async throws {
        let fixture = try SelectAssetContractFixture()
        let asset = SelectAssetContractFixture.asset()
        await fixture.load([asset], test: self)
        fixture.presenter.selectItem(at: 0)
        fixture.presenter.didReceiveAccountInfo(result: .failure(URLError(.badServerResponse)), for: asset)
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testQueuedBackgroundFailureIsRecheckedAfterClose() async throws {
        let fixture = try SelectAssetContractFixture()
        let queued = DispatchSemaphore(value: 0)
        let presenter = fixture.presenter
        DispatchQueue.global().async {
            presenter.didReceiveChainAssets(result: .failure(URLError(.notConnectedToInternet)))
            queued.signal()
        }
        XCTAssertEqual(queued.wait(timeout: .now() + 2), .success)
        fixture.presenter.willDisappear()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testCurrentBalanceFailureStillReachesUser() throws {
        let fixture = try SelectAssetContractFixture()
        fixture.presenter.didReceiveAccountInfo(
            result: .failure(URLError(.badServerResponse)),
            for: SelectAssetContractFixture.asset()
        )
        XCTAssertEqual((fixture.router.errors.first as? URLError)?.code, .badServerResponse)
    }
}
