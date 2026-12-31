import UIKit
import XCTest
@testable import fearless

@MainActor
final class ReceiveRequestActionsContractTests: XCTestCase {
    func testInitialViewIdentifiesExactNetworkWalletAndAddress() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        let model = try XCTUnwrap(fixture.view.models.last)
        XCTAssertEqual(model.networkName, fixture.asset.chain.name)
        XCTAssertEqual(model.asset, fixture.asset.asset.symbolUppercased)
        XCTAssertEqual(model.accountName, fixture.wallet.name)
        XCTAssertEqual(model.address, try fixture.address())
        XCTAssertFalse(model.isSora)
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertNil(fixture.view.balances.last ?? nil)
        XCTAssertTrue(fixture.view.inputs.isEmpty)
    }

    func testSoraViewReceivesAmountInputAndBalance() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        XCTAssertTrue(try XCTUnwrap(fixture.view.models.last).isSora)
        XCTAssertNotNil(fixture.view.balances.last ?? nil)
        XCTAssertNotNil(fixture.view.inputs.last ?? nil)
    }

    func testShareUsesFullAddressReviewedImageAndNetwork() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        let image = UIImage()
        fixture.presenter.share(qrImage: image)
        XCTAssertTrue(fixture.shares.requests.isEmpty)
        let shown = expectation(description: "Receive screen displayed the QR for this address")
        fixture.view.onImage = { shown.fulfill() }
        fixture.qrService.gate.resolve(0, .success(image))
        await fulfillment(of: [shown], timeout: 2)
        fixture.presenter.share(qrImage: try XCTUnwrap(fixture.view.images.last))
        let share = try XCTUnwrap(fixture.shares.requests.first)
        XCTAssertEqual(share.address, try fixture.address())
        XCTAssertTrue(share.image === image)
        XCTAssertEqual(share.symbol, fixture.asset.asset.symbolUppercased)
        XCTAssertEqual(share.network, fixture.asset.chain.name)
        XCTAssertEqual(fixture.router.shared.first as? [String], ["reviewed-share-source"])
    }

    func testAssetChooserReceivesWalletExactSelectionAndChainCatalog() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        fixture.presenter.didTapSelectAsset()
        let request = try XCTUnwrap(fixture.router.selections.first)
        XCTAssertEqual(request.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(request.selected, fixture.asset.asset.id)
        XCTAssertEqual(
            Set(request.assets?.map(\.chainAssetId) ?? []),
            Set(fixture.asset.chain.chainAssets.map(\.chainAssetId))
        )
    }

    func testAccountOptionsPresentExactSelectedAddress() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        fixture.presenter.presentAccountOptions()
        let alert = try XCTUnwrap(fixture.view.presentationController.presentations
            .first as? UIAlertController)
        XCTAssertEqual(alert.title?.replacingOccurrences(of: "\n", with: ""), try fixture.address())
        XCTAssertEqual(alert.preferredStyle, .actionSheet)
        XCTAssertEqual(alert.actions.map(\.style), [.default, .cancel])
    }

    func testAccountOptionsBeforeViewIsLoadedDoNothing() throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        fixture.presenter.presentAccountOptions()
        XCTAssertTrue(fixture.view.presentationController.presentations.isEmpty)
    }
}
