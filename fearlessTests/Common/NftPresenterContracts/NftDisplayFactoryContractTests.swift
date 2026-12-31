import XCTest
@testable import fearless

final class NftDisplayFactoryContractTests: XCTestCase {
    func testDetailFactoryDecodesFullWidthTokenIdsWithoutPrecisionLoss() {
        let token = NftPresenterContractModels.token(id: "0x" + String(repeating: "ff", count: 32))
        let model = NftDetailViewModelFactory().buildViewModel(with: token, nftType: .owned, ownerString: "owner")
        XCTAssertEqual(model.tokenId, "115792089237316195423570985008687907853269984665640564039457584007913129639935")
        XCTAssertEqual(model.owner, "owner")
        XCTAssertEqual(model.nft, token)
    }

    func testDetailFactoryDoesNotInventANumberForMalformedTokenIds() {
        let token = NftPresenterContractModels.token(id: "invalid-id")
        let model = NftDetailViewModelFactory().buildViewModel(with: token, nftType: .available, ownerString: nil)
        XCTAssertNil(model.tokenId)
        XCTAssertNil(model.owner)
        if case .available = model.nftType {} else {
            XCTFail("Available token became owned")
        }
    }

    func testOwnerFactoryUsesTheFirstOwnerWhenThisWalletIsNotPresent() {
        let factory = NftDetailViewModelFactory()
        XCTAssertEqual(
            factory.buildOwnerString(owners: ["first", "second"], address: "absent", locale: Locale(identifier: "en")),
            R.string.localizable.commonAndOthersPlaceholder("first", preferredLanguages: ["en"])
        )
        XCTAssertEqual(factory.buildOwnerString(owners: [], address: "absent", locale: Locale(identifier: "en")), "")
    }

    func testCollectionFactoryDeduplicatesOwnedTokenIdsAndPreservesAvailableOrder() {
        let first = NftPresenterContractModels.token(title: "Owned first", id: "0x01")
        let duplicate = NftPresenterContractModels.token(title: "Alternate metadata", id: "0x01")
        let second = NftPresenterContractModels.token(title: "Available second", id: "0x02")
        let third = NftPresenterContractModels.token(title: "Available third", id: "0x03")
        let collection = NftPresenterContractModels.collection(owned: [first], available: [third, duplicate, second])
        let model = NftCollectionViewModelFactory().buildViewModel(from: collection, locale: Locale(identifier: "ja"))
        XCTAssertEqual(model.ownedCellModels.map(\.nft), [first])
        XCTAssertEqual(model.availableCellModels.map(\.nft), [third, second])
        XCTAssertTrue(model.availableCellModels.allSatisfy { $0.locale.identifier == "ja" })
    }

    func testCollectionFactoryUsesCollectionDescriptionEvenWhenThereAreNoOwnedTokens() {
        let collection = NftPresenterContractModels.collection()
        let model = NftCollectionViewModelFactory().buildViewModel(from: collection, locale: Locale(identifier: "en"))
        XCTAssertEqual(model.collectionDescription, "Collection description")
        XCTAssertTrue(model.ownedCellModels.isEmpty)
        XCTAssertTrue(model.availableCellModels.isEmpty)
    }

    func testCollectionDescriptionIsNotReplacedByStaleEmbeddedTokenCollection() {
        let embedded = NftPresenterContractModels.collection(name: "Embedded collection")
        let token = NftPresenterContractModels.token(collection: embedded)
        var collection = NftPresenterContractModels.collection(owned: [token])
        collection = NFTCollection(
            address: collection.address,
            numberOfTokens: nil,
            isSpam: false,
            title: "Current",
            name: "Current",
            creator: nil,
            price: nil,
            media: nil,
            tokenType: .erc721,
            desc: "Current collection description",
            opensea: nil,
            chain: collection.chain,
            totalSupply: nil,
            nfts: [token],
            availableNfts: []
        )
        let model = NftCollectionViewModelFactory().buildViewModel(from: collection, locale: Locale(identifier: "en"))
        XCTAssertEqual(model.collectionDescription, "Current collection description")
    }

    func testCollectionFactoryKeepsTokenNamesDescriptionsTypesAndLocale() throws {
        let owned = NftPresenterContractModels.token(title: "Owned", id: "0x01")
        let available = NftPresenterContractModels.token(title: "Available", id: "0x02")
        let collection = NftPresenterContractModels.collection(owned: [owned], available: [available])
        let model = NftCollectionViewModelFactory().buildViewModel(from: collection, locale: Locale(identifier: "de"))
        XCTAssertEqual(model.ownedCellModels.first?.name, "Owned")
        XCTAssertEqual(model.availableCellModels.first?.name, "Available")
        XCTAssertEqual(model.ownedCellModels.first?.description, "Token description")
        XCTAssertEqual(model.availableCellModels.first?.locale.identifier, "de")
        if case .owned = try XCTUnwrap(model.ownedCellModels.first).type {} else {
            XCTFail("Owned type lost")
        }
        if case .available = try XCTUnwrap(model.availableCellModels.first).type {} else {
            XCTFail("Available type lost")
        }
    }
}
