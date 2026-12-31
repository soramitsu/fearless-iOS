import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class NftDetailsPresenterContractTests: XCTestCase {
    func testLoadingConnectsTheInteractorWithoutInventingTokenMetadata() throws {
        let f = try NftDetailsPresenterFixture()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.view?.models.count, 0)
    }

    func testReceivedMetadataBuildsTheRealDetailModel() throws {
        let f = try NftDetailsPresenterFixture()
        let token = NftPresenterContractModels.token(title: "Fetched title", collection: NftPresenterContractModels.collection())
        f.presenter.didReceive(nft: token)
        let model = try XCTUnwrap(f.view?.models.last)
        XCTAssertEqual(model.nft, token)
        XCTAssertEqual(model.nftName, "Fetched title")
        XCTAssertEqual(model.nftDescription, "Token description")
        XCTAssertEqual(model.collectionName, "Collection title")
        XCTAssertEqual(model.creator, "Collection creator")
        XCTAssertEqual(model.tokenId, "42")
        XCTAssertEqual(model.tokenType, "ERC721")
        XCTAssertNil(model.owner)
        XCTAssertNil(model.imageViewModel)
    }

    func testOwnerSelectionPrefersThisWalletAndIncludesTheMultipleOwnerLabel() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didReceive(owners: ["another-owner", "owner-address"])
        XCTAssertEqual(
            f.view?.models.last?.owner,
            R.string.localizable.commonAndOthersPlaceholder("owner-address", preferredLanguages: ["en"])
        )
    }

    func testSingleOwnerAndEmptyOwnerRefreshReplaceThePreviousOwnerText() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didReceive(owners: ["only-owner"])
        XCTAssertEqual(f.view?.models.last?.owner, "only-owner")
        f.presenter.didReceive(owners: [])
        XCTAssertEqual(f.view?.models.last?.owner, "")
    }

    func testOwnerArrivalDoesNotRevertFetchedTokenMetadata() throws {
        let f = try NftDetailsPresenterFixture()
        let token = NftPresenterContractModels.token(title: "Fetched title")
        f.presenter.didReceive(nft: token)
        f.presenter.didReceive(owners: ["owner-address"])
        XCTAssertEqual(f.view?.models.last?.nft, token)
        XCTAssertEqual(f.view?.models.last?.nftName, "Fetched title")
        XCTAssertEqual(f.view?.models.last?.owner, "owner-address")
    }

    func testMetadataArrivalDoesNotDiscardOwnersThatArrivedFirst() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didReceive(owners: ["only-owner"])
        f.presenter.didReceive(nft: NftPresenterContractModels.token(title: "Fetched title"))
        XCTAssertEqual(f.view?.models.last?.nftName, "Fetched title")
        XCTAssertEqual(f.view?.models.last?.owner, "only-owner")
    }

    func testBackSendAndCopyRouteThroughTheirSeparateActions() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didBackButtonTapped()
        f.presenter.didTapSendButton()
        f.presenter.didTapCopy()
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(f.router.dismissals.compactMap { $0?.controller }.first === f.view)
        let send = try XCTUnwrap(f.router.sends.first)
        XCTAssertEqual(send.nft, f.original)
        XCTAssertEqual(send.wallet.metaId, f.wallet.metaId)
        XCTAssertTrue(send.view?.controller === f.view)
        XCTAssertEqual(f.router.statuses, [true])
        XCTAssertTrue(f.router.shares.isEmpty)
    }

    func testSharingWithoutMediaContainsTheCurrentPresentedFields() throws {
        let token = NftPresenterContractModels.token(collection: NftPresenterContractModels.collection())
        let f = try NftDetailsPresenterFixture(type: .available, nft: token)
        f.presenter.didReceive(nft: token)
        f.presenter.didReceive(owners: ["only-owner"])
        f.presenter.didTapShareButton()
        let sources = try XCTUnwrap(f.router.shares.first)
        let text = sources.compactMap { ($0 as? TextSharingSource)?.message }
        XCTAssertEqual(sources.count, 7)
        XCTAssertEqual(text.count, sources.count)
        XCTAssertTrue(text.contains { $0.hasSuffix(": Collection title") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": only-owner") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": Collection creator") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": 42") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": ERC721") })
        XCTAssertTrue(f.router.sends.isEmpty)
    }

    func testSharingBeforeMetadataContainsOnlyTheAddressMessage() throws {
        let f = try NftDetailsPresenterFixture()
        f.presenter.didTapShareButton()
        let sources = try XCTUnwrap(f.router.shares.first)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(
            (sources.first as? TextSharingSource)?.message,
            R.string.localizable.nftShareAddress("owner-address", preferredLanguages: ["en"])
        )
    }

    func testLocalizationRebuildsTheOwnerSummaryWithoutDroppingFetchedMetadata() throws {
        let f = try NftDetailsPresenterFixture()
        let token = NftPresenterContractModels.token(title: "Fetched title")
        f.presenter.didReceive(nft: token)
        f.presenter.didReceive(owners: ["owner-address", "another-owner"])
        f.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        f.presenter.applyLocalization()
        XCTAssertEqual(
            f.view?.models.last?.owner,
            R.string.localizable.commonAndOthersPlaceholder("owner-address", preferredLanguages: ["ja"])
        )
        XCTAssertEqual(f.view?.models.last?.nft, token)
    }

    func testPresenterDoesNotRetainTheDetailView() throws {
        let f = try NftDetailsPresenterFixture()
        weak var view = f.view
        f.view = nil
        XCTAssertNil(view)
        f.presenter.didReceive(nft: f.original)
        f.presenter.didReceive(owners: [])
        XCTAssertTrue(f.router.sends.isEmpty)
    }
}
