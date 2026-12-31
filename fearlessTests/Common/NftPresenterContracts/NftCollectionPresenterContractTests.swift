import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class NftCollectionPresenterContractTests: XCTestCase {
    func testLoadingInstallsOutputAndAppearanceStartsTheInitialFetch() throws {
        let f = try NftCollectionPresenterFixture()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.appearances, 0)
        f.presenter.viewAppeared()
        XCTAssertEqual(f.input.appearances, 1)
        XCTAssertEqual(f.input.fetches, 0)
    }

    func testPaginationAndBackUseIndependentInteractorAndRouterActions() throws {
        let f = try NftCollectionPresenterFixture()
        f.presenter.loadNext()
        f.presenter.loadNext()
        f.presenter.didBackButtonTapped()
        XCTAssertEqual(f.input.fetches, 2)
        XCTAssertEqual(f.input.appearances, 0)
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(f.router.dismissals.compactMap { $0?.controller }.first === f.view)
    }

    func testReceivingACollectionRendersItsOwnedAndAvailableTokensInOrder() throws {
        let f = try NftCollectionPresenterFixture()
        let owned = NftPresenterContractModels.token(title: "Owned", id: "0x01")
        let available = NftPresenterContractModels.token(title: "Available", id: "0x02")
        let collection = NftPresenterContractModels.collection(owned: [owned], available: [owned, available])
        f.presenter.didReceive(collection: collection)
        let model = try XCTUnwrap(f.view?.models.last)
        XCTAssertEqual(model.collectionName, "Collection title")
        XCTAssertEqual(model.ownedCellModels.map(\.nft), [owned])
        XCTAssertEqual(model.availableCellModels.map(\.nft), [available])
        XCTAssertEqual(f.factory.collections, [collection])
        XCTAssertTrue(model.ownedCellModels.allSatisfy { $0.locale.identifier.hasPrefix("en") })
    }

    func testReplacingCollectionClearsOldTokensRatherThanAppendingThem() throws {
        let f = try NftCollectionPresenterFixture()
        f.presenter.didReceive(collection: NftPresenterContractModels.collection(owned: [NftPresenterContractModels.token()]))
        f.presenter.didReceive(collection: NftPresenterContractModels.collection(name: "Replacement"))
        let model = try XCTUnwrap(f.view?.models.last)
        XCTAssertEqual(model.collectionName, "Replacement")
        XCTAssertTrue(model.ownedCellModels.isEmpty)
        XCTAssertTrue(model.availableCellModels.isEmpty)
    }

    func testSelectionForwardsTheExactTokenWalletAddressAndAvailableType() throws {
        let f = try NftCollectionPresenterFixture()
        let token = NftPresenterContractModels.token(title: "Selected", id: "0x03")
        f.presenter.didSelect(nft: token, type: .available)
        let route = try XCTUnwrap(f.router.details.first)
        XCTAssertEqual(route.nft, token)
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertEqual(route.address, "owner-address")
        XCTAssertTrue(route.view?.controller === f.view)
        if case .available = route.type {} else {
            XCTFail("Selected type changed")
        }
        XCTAssertTrue(f.router.sends.isEmpty)
    }

    func testOwnedTokenActionRoutesSendWithoutPreparingAShare() throws {
        let f = try NftCollectionPresenterFixture()
        let token = NftPresenterContractModels.token()
        f.presenter.didTapActionButton(nft: token, type: .owned)
        let route = try XCTUnwrap(f.router.sends.first)
        XCTAssertEqual(route.nft, token)
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertTrue(route.view?.controller === f.view)
        XCTAssertTrue(f.router.shares.isEmpty)
    }

    func testAvailableTokenActionSharesMetadataWithoutStartingSend() throws {
        let f = try NftCollectionPresenterFixture()
        let token = NftPresenterContractModels.token(collection: NftPresenterContractModels.collection())
        f.presenter.didTapActionButton(nft: token, type: .available)
        let sources = try XCTUnwrap(f.router.shares.first)
        let text = sources.compactMap { ($0 as? TextSharingSource)?.message }
        XCTAssertEqual(text.count, 7)
        XCTAssertEqual(text.count, sources.count)
        XCTAssertTrue(text.contains { $0.hasSuffix(": Collection title") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": owner-address") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": Collection creator") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": 42") })
        XCTAssertTrue(text.contains { $0.hasSuffix(": ERC721") })
        XCTAssertTrue(f.router.sends.isEmpty)
        XCTAssertTrue(f.router.details.isEmpty)
    }

    func testSharingMalformedTokenIdOmitsTheNumberWithoutInventingZero() throws {
        let f = try NftCollectionPresenterFixture()
        f.presenter.didTapActionButton(nft: NftPresenterContractModels.token(id: "invalid-id"), type: .available)
        let sources = try XCTUnwrap(f.router.shares.first)
        let text = sources.compactMap { ($0 as? TextSharingSource)?.message }
        XCTAssertEqual(text.count, 4)
        XCTAssertFalse(text.contains { $0.hasPrefix(R.string.localizable.nftTokenidTitle(preferredLanguages: ["en"]) + ":") })
    }

    func testLocaleChangeRebuildsTheCurrentCollectionAndCellLocales() throws {
        let f = try NftCollectionPresenterFixture()
        let collection = NftPresenterContractModels.collection(owned: [NftPresenterContractModels.token()])
        f.presenter.didReceive(collection: collection)
        f.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        f.presenter.applyLocalization()
        XCTAssertEqual(f.factory.collections.last, collection)
        XCTAssertTrue(f.factory.locales.last?.identifier.hasPrefix("ja") == true)
        XCTAssertTrue(f.view?.models.last?.ownedCellModels.first?.locale.identifier.hasPrefix("ja") == true)
    }

    func testLocaleChangeBeforeDataDoesNotInventAnEmptyCollection() throws {
        let f = try NftCollectionPresenterFixture()
        f.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        f.presenter.applyLocalization()
        XCTAssertTrue(f.factory.collections.isEmpty)
        XCTAssertEqual(f.view?.models.count, 0)
    }

    func testPresenterDoesNotRetainTheCollectionView() throws {
        let f = try NftCollectionPresenterFixture()
        weak var view = f.view
        f.view = nil
        XCTAssertNil(view)
        f.presenter.didReceive(collection: NftPresenterContractModels.collection())
        XCTAssertEqual(f.factory.collections.count, 1)
        XCTAssertTrue(f.router.sends.isEmpty)
    }
}
