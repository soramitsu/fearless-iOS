import Foundation
import TonAPI
import TonSwift
import XCTest
@testable import fearless

final class TonEventMetadataTests: XCTestCase {
    private typealias Fix = TonEventModelFixture

    func testWalletAccountPreservesFlagsNameAndCanonicalAddress() throws {
        let value = try WalletAccount(accountAddress: Fix.account())
        Fix.assertAddress(value.address, equals: Fix.owner)
        XCTAssertEqual(value.name, "Named account")
        XCTAssertTrue(value.isScam)
        XCTAssertFalse(value.isWallet)
        XCTAssertThrowsError(try WalletAccount(accountAddress: Fix.account("invalid")))
    }

    func testWalletAddressConversionAcceptsRawFriendlyAndHexAccountId() throws {
        let friendly = try TonSwift.Address.parse(Fix.owner).toFriendly(bounceable: false).toString()
        for address in [Fix.owner, friendly, "0x" + String(repeating: "11", count: 32)] {
            let value = try WalletAccount(address: address)
            Fix.assertAddress(value.address, equals: Fix.owner)
            XCTAssertNil(value.name)
            XCTAssertFalse(value.isScam)
            XCTAssertTrue(value.isWallet)
        }
        XCTAssertThrowsError(try WalletAccount(address: "not-an-address"))
        XCTAssertThrowsError(try WalletAccount(address: "0x" + String(repeating: "zz", count: 32)))
    }

    func testSimplePreviewPreservesImagesAndDropsOnlyInvalidOptionalAccounts() {
        var source = Fix.preview()
        source.accounts = [Fix.account(), Fix.account("invalid"), Fix.account(Fix.peer)]
        let value = AccountEventAction.SimplePreview(simplePreview: source)
        XCTAssertEqual(value.name, "Action")
        XCTAssertEqual(value.description, "Description")
        XCTAssertEqual(value.image?.absoluteString, "https://example.org/action.png")
        XCTAssertEqual(value.valueImage?.absoluteString, "https://example.org/value.png")
        XCTAssertEqual(value.value, "12 TON")
        XCTAssertEqual(value.accounts.map { $0.address.toRaw() }, [Fix.owner, Fix.peer])
        source.action_image = nil
        source.value_image = nil
        source.value = nil
        source.accounts = []
        let empty = AccountEventAction.SimplePreview(simplePreview: source)
        XCTAssertNil(empty.image)
        XCTAssertNil(empty.valueImage)
        XCTAssertNil(empty.value)
        XCTAssertTrue(empty.accounts.isEmpty)
    }

    func testJettonMetadataPreservesVerificationAndEmptySymbolIsAbsent() throws {
        var source = Fix.jetton()
        source.symbol = ""
        source.decimals = 0
        let value = try TonJettonInfo(jettonPreview: source)
        XCTAssertEqual(value.name, "Token")
        XCTAssertNil(value.symbol)
        XCTAssertEqual(value.imageURL?.absoluteString, "https://example.org/token.png")
        XCTAssertEqual(value.verification, "whitelist")
        XCTAssertEqual(value.fractionDigits, 0)
        XCTAssertNil(value.description)
        XCTAssertNil(value.capabilities)
        source.address = "invalid"
        XCTAssertThrowsError(try TonJettonInfo(jettonPreview: source))
    }

    func testAccountEventsPaginationContextPreservesFullInt64Values() throws {
        let events = TonAccountEvents(
            address: try TonSwift.Address.parse(Fix.owner),
            events: [],
            startFrom: Int64.max,
            nextFrom: 0
        )
        XCTAssertEqual(events.toContext(), ["startFrom": "9223372036854775807", "nextFrom": "0"])
    }

    func testNftMetadataPreservesCollectionOwnerDnsAndSupportedTraitValues() throws {
        var source = try Fix.nft(metadata: [
            "name": "Collectible", "image": "https://example.org/metadata.png", "description": "A collectible",
            "render_type": "hidden", "attributes": [
                ["trait_type": "Color", "value": "Blue"], ["trait_type": "Level", "value": 7],
                ["trait_type": "Score", "value": 1.25], ["trait_type": "Nested", "value": ["x": "y"]],
                ["trait_type": "Missing"], ["value": "No trait"], "not an object"
            ]
        ])
        source.owner = Fix.account()
        source.collection = .init(address: Fix.token, name: "Collection", description: "Collection description")
        source.dns = "collectible.ton"
        let value = try TonNFT(nftItem: source)
        Fix.assertAddress(value.address, equals: Fix.contract)
        Fix.assertAddress(value.owner?.address, equals: Fix.owner)
        Fix.assertAddress(value.collection?.address, equals: Fix.token)
        XCTAssertEqual(value.collection?.name, "Collection")
        XCTAssertEqual(value.collection?.description, "Collection description")
        XCTAssertEqual(value.name, "Collectible")
        XCTAssertEqual(value.description, "A collectible")
        XCTAssertEqual(value.dns, "collectible.ton")
        XCTAssertTrue(value.isHidden)
        XCTAssertEqual(value.attributes.map(\.key), ["Color", "Level", "Score", "Nested"])
        XCTAssertEqual(value.attributes.map(\.value), ["Blue", "7", "1.25", "-"])
    }

    func testNftOptionalInvalidOwnerAndCollectionDoNotHideValidMetadata() throws {
        var source = try Fix.nft()
        source.owner = Fix.account("invalid")
        source.collection = .init(address: "invalid", name: "Ignored", description: "Ignored")
        let value = try TonNFT(nftItem: source)
        XCTAssertNil(value.owner)
        XCTAssertNil(value.collection)
        XCTAssertFalse(value.isHidden)
        XCTAssertTrue(value.attributes.isEmpty)
        XCTAssertEqual(value.imageURL?.absoluteString, "https://example.org/metadata.png")
        source.address = "invalid"
        XCTAssertThrowsError(try TonNFT(nftItem: source))
    }

    func testNftPreviewSizesAreMappedByResolutionWithoutReplacingMetadataImage() throws {
        var source = try Fix.nft()
        source.previews = [
            .init(resolution: "1500x1500", url: "https://example.org/1500.png"),
            .init(resolution: "5x5", url: "https://example.org/5.png"),
            .init(resolution: "500x500", url: "https://example.org/500.png"),
            .init(resolution: "100x100", url: "https://example.org/100.png"),
            .init(resolution: "custom", url: "https://example.org/unknown.png")
        ]
        let value = try TonNFT(nftItem: source)
        XCTAssertEqual(value.imageURL?.absoluteString, "https://example.org/metadata.png")
        XCTAssertEqual(value.preview.size5?.absoluteString, "https://example.org/5.png")
        XCTAssertEqual(value.preview.size100?.absoluteString, "https://example.org/100.png")
        XCTAssertEqual(value.preview.size500?.absoluteString, "https://example.org/500.png")
        XCTAssertEqual(value.preview.size1500?.absoluteString, "https://example.org/1500.png")
    }

    func testNftWithoutMetadataImageOrPreviewsKeepsImageAbsent() throws {
        let value = try TonNFT(nftItem: Fix.nft(metadata: [:]))
        XCTAssertNil(value.imageURL)
        XCTAssertNil(value.preview.size5)
        XCTAssertNil(value.preview.size100)
        XCTAssertNil(value.preview.size500)
        XCTAssertNil(value.preview.size1500)
    }

    func testNftSaleRequiresValidMarketAndContractAddresses() throws {
        var source = try Fix.nft()
        source.sale = .init(
            address: Fix.contract,
            market: Fix.account(Fix.peer),
            price: .init(value: "7", token_name: "TON")
        )
        let value = try TonNFT(nftItem: source)
        Fix.assertAddress(value.sale?.address, equals: Fix.contract)
        Fix.assertAddress(value.sale?.market.address, equals: Fix.peer)
        XCTAssertNil(value.sale?.owner)
        source.sale?.address = "invalid"
        XCTAssertThrowsError(try TonNFT(nftItem: source))
        source.sale?.address = Fix.contract
        source.sale?.market = Fix.account("invalid")
        XCTAssertThrowsError(try TonNFT(nftItem: source))
    }
}
