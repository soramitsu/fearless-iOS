import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class NftCollectionTests: XCTestCase {
    private let factory = AlchemyNFTOperationFactory()

    func testOwnedTokensPreserveIdentityMetadataAndCollection() throws {
        let wrapper = factory.fetchNFTs(chain: chain(), address: "owner+&?", excludeFilters: filters)
        let remote: NetworkOperation<AlchemyOwnedNftsResponse> = try network(wrapper)
        let request = try remote.requestFactory.createRequest()
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.host, "eth-mainnet.g.alchemy.com")
        XCTAssertTrue(try XCTUnwrap(request.url).path.hasSuffix("/getNFTsForOwner"))
        XCTAssertEqual(try query(request, "owner"), ["owner+&?"])
        XCTAssertEqual(try query(request, "excludeFilters[]"), ["SPAM", "AIRDROPS"])
        let tokens = try XCTUnwrap(resolve(wrapper, remote, json: ["ownedNfts": [token]]))
        let item = try XCTUnwrap(tokens.first)
        XCTAssertEqual(tokens.count, 1)
        XCTAssertEqual(item.chain.chainId, "1")
        XCTAssertEqual(item.tokenId, "0x2a")
        XCTAssertEqual(item.smartContract, "0xcontract")
        XCTAssertEqual(item.tokenType, .erc1155)
        XCTAssertEqual(item.title, "Title")
        XCTAssertEqual(item.description, "Description")
        XCTAssertEqual(item.metadata?.name, "Metadata name")
        XCTAssertEqual(item.metadata?.description, "Metadata description")
        XCTAssertEqual(item.mediaThumbnail, "https://example.org/poster.png")
        XCTAssertEqual(item.media?.first?.mediaPath, "ipfs://art")
        XCTAssertEqual(item.collectionName, "Collection")
        XCTAssertEqual(item.collection?.creator, "0xcreator")
        XCTAssertEqual(item.collection?.totalSupply, "100000000000000000000")
    }

    func testOwnedTokensFallBackToMediaAndAllowMissingOptionalMetadata() throws {
        var fixture = token
        fixture.removeValue(forKey: "metadata")
        let wrapper = factory.fetchNFTs(chain: chain(), address: "owner", excludeFilters: [])
        let remote: NetworkOperation<AlchemyOwnedNftsResponse> = try network(wrapper)
        XCTAssertEqual(try query(remote.requestFactory.createRequest(), "excludeFilters[]"), [])
        let tokens = try XCTUnwrap(resolve(wrapper, remote, json: ["ownedNfts": [fixture, [:]]]))
        XCTAssertEqual(tokens.count, 2)
        XCTAssertEqual(tokens[0].mediaThumbnail, "https://example.org/thumb.png")
        XCTAssertNil(tokens[1].tokenId)
        XCTAssertNil(tokens[1].media)
        XCTAssertNil(tokens[1].collection?.address)
    }

    func testCollectionsPreserveSupplySpamPriceAndArtwork() throws {
        let wrapper = factory.fetchCollections(chain: chain("137"), address: "owner", excludeFilters: filters)
        let remote: NetworkOperation<AlchemyNftCollectionsResponse> = try network(wrapper)
        let request = try remote.requestFactory.createRequest()
        XCTAssertEqual(request.url?.host, "polygon-mainnet.g.alchemy.com")
        XCTAssertTrue(try XCTUnwrap(request.url).path.hasSuffix("/getContractsForOwner"))
        XCTAssertEqual(try query(request, "withMetadata"), ["true"])
        XCTAssertEqual(try query(request, "excludeFilters[]"), ["SPAM", "AIRDROPS"])
        let collections = try XCTUnwrap(resolve(wrapper, remote, json: ["contracts": [collection], "totalCount": 1]))
        let item = try XCTUnwrap(collections.first)
        XCTAssertEqual(collections.count, 1)
        XCTAssertEqual(item.address, "0xcontract")
        XCTAssertEqual(item.numberOfTokens, 2)
        XCTAssertEqual(item.isSpam, false)
        XCTAssertEqual(item.title, "Collection title")
        XCTAssertEqual(item.name, "Collection")
        XCTAssertEqual(item.creator, "0xcreator")
        XCTAssertEqual(item.price, 2.5)
        XCTAssertEqual(item.tokenType, .erc721)
        XCTAssertEqual(item.desc, "Collection description")
        XCTAssertEqual(item.media?.first?.format, "png")
        XCTAssertEqual(item.chain.chainId, "137")
    }

    func testCollectionPaginationPreservesOpaqueCursorAndMappings() throws {
        let cursor = "0x2a+&/?="
        let wrapper = factory.fetchCollectionNfts(chain: chain(), address: "0xcontract", nextId: cursor)
        let remote: NetworkOperation<AlchemyNftsResponse> = try network(wrapper)
        let request = try remote.requestFactory.createRequest()
        XCTAssertTrue(try XCTUnwrap(request.url).path.hasSuffix("/getNFTsForContract"))
        XCTAssertEqual(try query(request, "contractAddress"), ["0xcontract"])
        XCTAssertEqual(try query(request, "startToken"), [cursor])
        XCTAssertEqual(try query(request, "limit"), ["100"])
        XCTAssertEqual(try query(request, "withMetadata"), ["true"])
        let batch = try XCTUnwrap(resolve(wrapper, remote, json: ["nfts": [token], "nextToken": "next/+"]))
        XCTAssertEqual(batch.nextTokenId, "next/+")
        XCTAssertEqual(batch.nfts?.first?.tokenId, "0x2a")
        XCTAssertEqual(batch.nfts?.first?.metadata?.image, "https://example.org/poster.png")
        XCTAssertEqual(batch.nfts?.first?.collection?.price, 2.5)
        XCTAssertEqual(batch.nfts?.first?.media?.first?.format, "png")
    }

    func testFirstCollectionPageOmitsCursorAndEmptyPageTerminates() throws {
        let wrapper = factory.fetchCollectionNfts(chain: chain(), address: "contract", nextId: nil)
        let remote: NetworkOperation<AlchemyNftsResponse> = try network(wrapper)
        XCTAssertEqual(try query(remote.requestFactory.createRequest(), "startToken"), [])
        let batch = try XCTUnwrap(resolve(wrapper, remote, json: ["nfts": []]))
        XCTAssertEqual(batch.nfts, [])
        XCTAssertNil(batch.nextTokenId)
    }

    func testOwnersPreserveTokenAndContractWithoutQueryInjection() throws {
        let wrapper = factory.fetchOwners(for: chain("11155111"), address: "contract?&", tokenId: "42+&")
        let remote: NetworkOperation<AlchemyOwnersResponse?> = try network(wrapper)
        let request = try remote.requestFactory.createRequest()
        XCTAssertEqual(request.url?.host, "eth-sepolia.g.alchemy.com")
        XCTAssertTrue(try XCTUnwrap(request.url).path.hasSuffix("/getOwnersForNFT"))
        XCTAssertEqual(try query(request, "contractAddress"), ["contract?&"])
        XCTAssertEqual(try query(request, "tokenId"), ["42+&"])
        XCTAssertEqual(try resolve(wrapper, remote, json: ["owners": ["one", "two"]]), ["one", "two"])
    }

    func testUnsupportedChainsReturnErrorsWithoutNetworkDependencies() throws {
        for id in ["56", "97", "unknown"] {
            try assertUnsupported(factory.fetchNFTs(chain: chain(id), address: "owner", excludeFilters: []))
            try assertUnsupported(factory.fetchCollections(chain: chain(id), address: "owner", excludeFilters: []))
            try assertUnsupported(factory.fetchCollectionNfts(chain: chain(id), address: "contract", nextId: nil))
            try assertUnsupported(factory.fetchOwners(for: chain(id), address: "contract", tokenId: "1"))
        }
    }

    func testEveryEndpointPropagatesTransportMalformedAndMissingResponses() throws {
        try assertFailures(
            factory.fetchNFTs(chain: chain(), address: "o", excludeFilters: []),
            AlchemyOwnedNftsResponse.self
        )
        try assertFailures(
            factory.fetchCollections(chain: chain(), address: "o", excludeFilters: []),
            AlchemyNftCollectionsResponse.self
        )
        try assertFailures(
            factory.fetchCollectionNfts(chain: chain(), address: "c", nextId: nil),
            AlchemyNftsResponse.self
        )
        try assertFailures(factory.fetchOwners(for: chain(), address: "c", tokenId: "1"), AlchemyOwnersResponse?.self)
    }

    func testEveryEndpointRejectsHTTPFailuresEvenWhenTheBodyLooksValid() throws {
        try assertHTTPFailures(
            factory.fetchNFTs(chain: chain(), address: "o", excludeFilters: []),
            AlchemyOwnedNftsResponse.self
        )
        try assertHTTPFailures(
            factory.fetchCollections(chain: chain(), address: "o", excludeFilters: []),
            AlchemyNftCollectionsResponse.self
        )
        try assertHTTPFailures(
            factory.fetchCollectionNfts(chain: chain(), address: "c", nextId: nil),
            AlchemyNftsResponse.self
        )
        try assertHTTPFailures(
            factory.fetchOwners(for: chain(), address: "c", tokenId: "1"),
            AlchemyOwnersResponse?.self
        )
    }

    func testAbsentCollectionsAndOwnedTokensRemainAbsent() throws {
        let owned = factory.fetchNFTs(chain: chain(), address: "o", excludeFilters: [])
        let ownedRemote: NetworkOperation<AlchemyOwnedNftsResponse> = try network(owned)
        XCTAssertNil(try resolve(owned, ownedRemote, json: [:]))
        let collections = factory.fetchCollections(chain: chain(), address: "o", excludeFilters: [])
        let collectionsRemote: NetworkOperation<AlchemyNftCollectionsResponse> = try network(collections)
        XCTAssertNil(try resolve(collections, collectionsRemote, json: ["totalCount": 0]))
    }
}

private extension NftCollectionTests {
    var filters: [NftCollectionFilter] {
        [NftCollectionFilter(type: .spam), NftCollectionFilter(type: .airdrop)]
    }

    var media: [[String: Any]] {
        [["thumbnail": "https://example.org/thumb.png", "raw": "ipfs://art", "format": "png"]]
    }

    var collection: [String: Any] {
        ["address": "0xcontract", "numDistinctTokensOwned": 2, "isSpam": false,
         "title": "Collection title", "name": "Collection", "contractDeployer": "0xcreator",
         "totalSupply": "100000000000000000000", "tokenType": "ERC721", "media": media,
         "openSea": ["floorPrice": 2.5, "description": "Collection description"]]
    }

    var token: [String: Any] {
        ["id": ["tokenId": "0x2a", "tokenMetadata": ["tokenType": "ERC1155"]],
         "title": "Title", "description": "Description", "contract": ["address": "0xcontract"],
         "metadata": ["name": "Metadata name", "description": "Metadata description",
                      "poster": "https://example.org/poster.png"], "media": media, "contractMetadata": collection]
    }

    func chain(_ id: String = "1") -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: id,
            parentId: nil,
            paraId: nil,
            name: "Test chain",
            assets: [],
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            icon: nil,
            options: nil,
            externalApi: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    func network<
        Result,
        Remote
    >(_ wrapper: CompoundOperationWrapper<Result>) throws -> NetworkOperation<Remote> {
        XCTAssertEqual(wrapper.dependencies.count, 1)
        let operation = try XCTUnwrap(wrapper.dependencies.first as? NetworkOperation<Remote>)
        XCTAssertTrue(wrapper.targetOperation.dependencies.contains { $0 === operation })
        return operation
    }

    func query(_ request: URLRequest, _ name: String) throws -> [String] {
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        return (components.queryItems ?? []).filter { $0.name == name }.compactMap(\.value)
    }

    func resolve<Result, Remote>(
        _ wrapper: CompoundOperationWrapper<Result>, _ remote: NetworkOperation<Remote>, json: [String: Any]
    ) throws -> Result {
        remote.result = try remote.resultFactory.createResult(
            data: JSONSerialization.data(withJSONObject: json), response: nil, error: nil
        )
        remote.start()
        wrapper.targetOperation.start()
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    func assertUnsupported<Result>(_ wrapper: CompoundOperationWrapper<Result>) throws {
        XCTAssertTrue(wrapper.dependencies.isEmpty)
        wrapper.targetOperation.start()
        XCTAssertThrowsError(try XCTUnwrap(wrapper.targetOperation.result).get()) { error in
            guard case AlchemyNFTOperationFactoryError.chainUnsupported(name: "Test chain") = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func assertHTTPFailures<Result, Remote>(
        _ wrapper: CompoundOperationWrapper<Result>,
        _: Remote.Type
    ) throws {
        let remote: NetworkOperation<Remote> = try network(wrapper)
        let url = try XCTUnwrap(remote.requestFactory.createRequest().url)
        let body = try JSONSerialization.data(withJSONObject: [
            "ownedNfts": [], "contracts": [], "totalCount": 0, "nfts": [], "owners": []
        ])
        for status in [401, 429, 503] {
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            ))
            XCTAssertThrowsError(try remote.resultFactory.createResult(data: body, response: response, error: nil)
                .get())
        }
        let success = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        XCTAssertNoThrow(try remote.resultFactory.createResult(data: body, response: success, error: nil).get())
    }

    func assertFailures<Result, Remote>(_ wrapper: CompoundOperationWrapper<Result>, _: Remote.Type) throws {
        let remote: NetworkOperation<Remote> = try network(wrapper)
        let transport = URLError(.notConnectedToInternet)
        XCTAssertThrowsError(try remote.resultFactory.createResult(data: nil, response: nil, error: transport).get()) {
            XCTAssertEqual(($0 as? URLError)?.code, .notConnectedToInternet)
        }
        XCTAssertThrowsError(try remote.resultFactory.createResult(
            data: Data("not json".utf8),
            response: nil,
            error: nil
        ).get())
        XCTAssertThrowsError(try remote.resultFactory.createResult(data: nil, response: nil, error: nil).get())
        remote.result = .failure(transport)
        remote.start()
        wrapper.targetOperation.start()
        XCTAssertThrowsError(try XCTUnwrap(wrapper.targetOperation.result).get()) {
            XCTAssertEqual(($0 as? URLError)?.code, .notConnectedToInternet)
        }
    }
}
