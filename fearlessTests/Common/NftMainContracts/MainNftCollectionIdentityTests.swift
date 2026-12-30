import Web3
import XCTest
@testable import fearless

@MainActor
final class MainNftCollectionIdentityTests: MainNftInteractorTestCase {
    typealias Model = MainNftContractModels

    func testMatchingCollectionRetainsMetadataAndOwnedTokenOrder() async throws {
        let value = fixture()
        let collection = Model.collection("Golden collection")
        try await fetch(value, nfts: [Model.nft("2"), Model.nft("1")], collections: [collection])
        let result = try XCTUnwrap(value.output.deliveries.first?.first)
        XCTAssertEqual(result.name, "Golden collection")
        XCTAssertEqual(result.address, Model.contract)
        XCTAssertEqual(result.chain.chainId, "1")
        XCTAssertEqual(result.nfts?.compactMap(\.tokenId), ["2", "1"])
        XCTAssertEqual(value.output.mainThreadFlags, [true])
    }

    func testCollectionWithNoOwnedTokensIsOmitted() async throws {
        let value = fixture()
        let other = "0x" + String(repeating: "cd", count: 20)
        try await fetch(value, nfts: [Model.nft("1")], collections: [Model.collection(contract: other)])
        XCTAssertEqual(value.output.deliveries.count, 1)
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
    }

    func testReturnedCollectionOrderIsPreservedAfterDroppingUnownedCollections() async throws {
        let value = fixture()
        let other = "0x" + String(repeating: "cd", count: 20)
        try await fetch(value, nfts: [Model.nft("1"), Model.nft("2", contract: other)], collections: [
            Model.collection("Second", contract: other), Model.collection("Empty", contract: "missing"),
            Model.collection("First")
        ])
        XCTAssertEqual(value.output.deliveries.first?.compactMap(\.name), ["Second", "First"])
    }

    func testSameContractOnDifferentChainsNeverMixesTokens() async throws {
        let value = fixture()
        try await fetch(value, nfts: [
            Model.nft("eth", chain: Model.chain("1")), Model.nft("polygon", chain: Model.chain("137"))
        ], collections: [Model.collection(chain: Model.chain("1")), Model.collection(chain: Model.chain("137"))])
        let results = try XCTUnwrap(value.output.deliveries.first)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first?.nfts?.compactMap(\.tokenId), ["eth"])
        XCTAssertEqual(results.last?.nfts?.compactMap(\.tokenId), ["polygon"])
    }

    func testForeignChainTokenDoesNotKeepUnownedCollectionVisible() async throws {
        let value = fixture()
        try await fetch(
            value,
            nfts: [Model.nft("polygon", chain: Model.chain("137"))],
            collections: [Model.collection(chain: Model.chain("1"))]
        )
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
    }

    func testEthereumContractMatchingAcceptsHexLetterCaseDifferences() async throws {
        let value = fixture()
        let mixed = "0x" + String(repeating: "aB", count: 20)
        XCTAssertEqual(
            try EthereumAddress(hex: mixed, eip55: false).rawAddress,
            try EthereumAddress(hex: Model.contract, eip55: false).rawAddress
        )
        try await fetch(value, nfts: [Model.nft("1", contract: mixed)], collections: [Model.collection()])
        XCTAssertEqual(value.output.deliveries.first?.first?.nfts?.compactMap(\.tokenId), ["1"])
    }

    func testMissingContractAddressesDoNotJoinUnrelatedMetadata() async throws {
        let value = fixture()
        try await fetch(value, nfts: [Model.nft("1", contract: nil)], collections: [Model.collection(contract: nil)])
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
    }

    func testEmptyContractAddressesDoNotJoinUnrelatedMetadata() async throws {
        let value = fixture()
        try await fetch(value, nfts: [Model.nft("1", contract: "")], collections: [Model.collection(contract: "")])
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
    }

    func testNonEthereumContractNamesRemainCaseSensitive() async throws {
        let value = fixture()
        let chain = Model.chain("substrate", ethereum: false)
        try await fetch(
            value,
            nfts: [Model.nft("1", contract: "CaseSensitiveId", chain: chain)],
            collections: [Model.collection(contract: "casesensitiveid", chain: chain)]
        )
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
    }
}
