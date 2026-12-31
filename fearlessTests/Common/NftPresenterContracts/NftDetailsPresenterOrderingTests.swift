import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class NftDetailsPresenterOrderingTests: XCTestCase {
    func testSendAfterMetadataRefreshUsesTheLatestTokenWithTheOriginalWalletAndView() throws {
        let f = try NftDetailsPresenterFixture()
        let refreshed = NftPresenterContractModels.token(title: "Latest title", collection: NftPresenterContractModels.collection())
        f.presenter.didReceive(nft: refreshed)
        f.presenter.didReceive(owners: ["owner-address"])
        f.presenter.didTapSendButton()
        XCTAssertEqual(f.router.sends.count, 1)
        let route = try XCTUnwrap(f.router.sends.first)
        XCTAssertEqual(route.nft, refreshed)
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertTrue(route.view?.controller === f.view)
        XCTAssertTrue(f.router.shares.isEmpty)
        XCTAssertTrue(f.router.details.isEmpty)
    }

    func testEmptyOwnerRefreshStaysEmptyAcrossAnotherMetadataRefresh() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didReceive(nft: NftPresenterContractModels.token(title: "First response"))
        f.presenter.didReceive(owners: ["only-owner"])
        XCTAssertEqual(f.view?.models.last?.owner, "only-owner")
        f.presenter.didReceive(owners: [])
        XCTAssertEqual(f.view?.models.last?.owner, "")
        let refreshed = NftPresenterContractModels.token(title: "Second response")
        f.presenter.didReceive(nft: refreshed)
        let model = try XCTUnwrap(f.view?.models.last)
        XCTAssertEqual(model.nft, refreshed)
        XCTAssertEqual(model.nftName, "Second response")
        XCTAssertEqual(model.owner, "")
        XCTAssertEqual(f.view?.models.count, 4)
    }

    func testLocaleBeforeDetailsDataDoesNotInventAModelAndFirstOwnersUseTheNewLocale() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        f.presenter.applyLocalization()
        XCTAssertEqual(f.view?.models.count, 0)
        XCTAssertEqual(f.input.setups, 1)
        f.presenter.didReceive(owners: ["someone-else", "owner-address"])
        XCTAssertEqual(f.view?.models.count, 1)
        let model = try XCTUnwrap(f.view?.models.last)
        XCTAssertEqual(model.nft, f.original)
        XCTAssertEqual(
            model.owner,
            R.string.localizable.commonAndOthersPlaceholder("owner-address", preferredLanguages: ["ja"])
        )
        XCTAssertTrue(f.router.sends.isEmpty)
        XCTAssertTrue(f.router.shares.isEmpty)
    }
}
