import Foundation
import XCTest
@testable import fearless

final class AlchemyNftPaginationTests: AlchemyNftTestCase {
    func testOwnedNftsFollowPageKeyWithoutLosingOwnerOrFilters() async throws {
        let probe = fixture(); let cursor = "synthetic-page/2+=="
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "1")], "totalCount": 2, "pageKey": cursor
        ]))
        try probe.queue.respond(.init(endpoint: .nfts, cursor: cursor), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "2")], "totalCount": 2
        ]))
        let values = try await result(probe.nfts(filters: [NftCollectionFilter(type: .spam)]))
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.compactMap(\.tokenId), ["1", "2"])
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, cursor])
        XCTAssertEqual(probe.queue.requests.map(\.route.address), [AlchemyNftFixture.owner, AlchemyNftFixture.owner])
        XCTAssertEqual(probe.queue.requests.map(\.filters), [["SPAM"], ["SPAM"]])
    }

    func testCollectionsFollowPageKeyWithoutDroppingSecondContract() async throws {
        let probe = fixture(); let cursor = "collections-page-2"
        try probe.queue.respond(.init(endpoint: .collections), with: .json([
            "contracts": [["address": AlchemyNftFixture.contract, "numDistinctTokensOwned": 3]],
            "totalCount": 2, "pageKey": cursor
        ]))
        try probe.queue.respond(.init(endpoint: .collections, cursor: cursor), with: .json([
            "contracts": [["address": AlchemyNftFixture.otherContract, "numDistinctTokensOwned": 5]], "totalCount": 2
        ]))
        let values = try await result(probe.collections())
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.compactMap(\.address), [AlchemyNftFixture.contract, AlchemyNftFixture.otherContract])
        XCTAssertEqual(values.compactMap(\.numberOfTokens), [3, 5])
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, cursor])
        XCTAssertEqual(probe.queue.requests.map(\.route.address), [AlchemyNftFixture.owner, AlchemyNftFixture.owner])
    }

    func testV3ContractPageKeyRoundTripsAsHexOffsetOnNextPage() async throws {
        let probe = fixture(); let cursor = "0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
        try probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract),
            with: .json(["nfts": [AlchemyNftPayloads.modernNft(ownerResponse: false)], "pageKey": cursor])
        )
        try probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract, cursor: cursor),
            with: .json(["nfts": [AlchemyNftPayloads.modernNft(
                id: AlchemyNftPayloads.hugeToken,
                ownerResponse: false
            )]])
        )
        let first = try await result(probe.page())
        let next = try XCTUnwrap(first.nextTokenId)
        let second = try await result(probe.page(cursor: next))
        XCTAssertEqual(next, cursor)
        XCTAssertEqual(second.nfts?.first?.tokenId, AlchemyNftPayloads.hugeToken)
        XCTAssertNil(second.nextTokenId)
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, cursor])
    }

    func testV3EmptyContractPageRetainsContinuation() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract),
            with: .json(["nfts": [], "pageKey": "45"])
        )
        let batch = try await result(probe.page())
        XCTAssertEqual(batch.nfts, [])
        XCTAssertEqual(batch.nextTokenId, "45")
    }

    func testV3TerminalEmptyOwnerPageCompletesWithoutAnotherRequest() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [], "totalCount": 0, "pageKey": NSNull()])
        )
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.queue.requests.count, 1)
        XCTAssertEqual(probe.logger.errorCount, 0)
    }

    func testLegacyNextTokenTransitionPreservesExactOffsetAndToken() async throws {
        let probe = fixture(); let cursor = "0x000000000000002b"
        try probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract, cursor: cursor),
            with: .json(["nfts": [AlchemyNftPayloads.legacyNft(id: "0x2b")], "nextToken": "0x2c"])
        )
        let batch = try await result(probe.page(cursor: cursor))
        XCTAssertEqual(batch.nfts?.first?.tokenId, "0x2b")
        XCTAssertEqual(batch.nextTokenId, "0x2c")
        XCTAssertEqual(probe.queue.requests.first?.route.cursor, cursor)
        XCTAssertEqual(probe.queue.requests.first?.metadata, "true")
        XCTAssertEqual(probe.queue.requests.first?.limit, "100")
    }
}
