import Foundation
import XCTest
@testable import fearless

final class AlchemyNftRecoveryTests: AlchemyNftTestCase {
    func testEmptyOwnedPageStillFollowsItsContinuation() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [], "pageKey": "next"]))
        try probe.queue.respond(.init(endpoint: .nfts, cursor: "next"), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "93")]
        ]))
        let values = try await result(probe.nfts())
        XCTAssertEqual(values.compactMap(\.tokenId), ["93"])
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, "next"])
        XCTAssertEqual(probe.logger.errorCount, 0)
    }

    func testRepeatedOwnedCursorFailsClosedWithoutAThirdRequest() async throws {
        let probe = fixture()
        for cursor in [nil, "repeat"] as [String?] {
            try probe.queue.respond(.init(endpoint: .nfts, cursor: cursor), with: .json([
                "ownedNfts": [AlchemyNftPayloads.modernNft()], "pageKey": "repeat"
            ]))
        }
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.queue.requests.count, 2)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }

    func testRepeatedCollectionCursorDoesNotReportPartialHoldings() async throws {
        let probe = fixture()
        for cursor in [nil, "repeat"] as [String?] {
            try probe.queue.respond(.init(endpoint: .collections, cursor: cursor), with: .json([
                "contracts": [AlchemyNftPayloads.collection()], "totalCount": 2, "pageKey": "repeat"
            ]))
        }
        let values = try await result(probe.collections())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.queue.requests.count, 2)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }

    func testSecondPageFailureDiscardsIncompleteSnapshotAndNextRequestRecovers() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "1")], "pageKey": "next"
        ]))
        try probe.queue.respond(.init(endpoint: .nfts, cursor: "next"), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "2")]
        ], status: 503))
        let failed = try await result(probe.nfts())
        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "3")]
        ]))
        let recovered = try await result(probe.nfts())
        XCTAssertEqual(recovered.compactMap(\.tokenId), ["3"])
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, "next", nil])
    }

    func testCancelledCollectionReturnsBeforeItsHeldResponseIsReleased() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .collections), with: .json([
            "contracts": [AlchemyNftPayloads.collection()], "totalCount": 1
        ], gate: gate))
        let attempt = probe.collections()
        await fulfillment(of: [gate.started], timeout: 2)
        attempt.cancel()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(probe.logger.errorCount, 0)
        gate.release()
    }

    func testCancellationDuringSecondPagePreventsNextPageAndPartialReturn() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "1")], "pageKey": "second"
        ]))
        try probe.queue.respond(.init(endpoint: .nfts, cursor: "second"), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "2")], "pageKey": "third"
        ], gate: gate))
        let attempt = probe.nfts()
        await fulfillment(of: [gate.started], timeout: 2)
        attempt.cancel()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is CancellationError) }
        gate.release()
        XCTAssertEqual(probe.queue.requests.map(\.route.cursor), [nil, "second"])
        XCTAssertEqual(probe.logger.errorCount, 0)
    }

    func testUnknownModernTokenTypeDoesNotEraseIdOrContractMetadata() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.modernNft(id: "71", tokenType: "UNRECOGNIZED")]
        ]))
        let values = try await result(probe.nfts()); let value = try XCTUnwrap(values.first)
        XCTAssertEqual(value.tokenId, "71")
        XCTAssertNil(value.tokenType)
        XCTAssertEqual(value.collection?.address, AlchemyNftFixture.contract)
        XCTAssertEqual(value.collection?.displayName, "Modern gallery")
    }

    func testImageCacheFallbackRetainsNormalizedOriginalAndImageFormat() async throws {
        let probe = fixture(); var item = AlchemyNftPayloads.modernNft()
        item["image"] = ["cachedUrl": "https://media.invalid/cache.png", "originalUrl": "ipfs://art/original.png",
                         "contentType": "image/png"]
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [item]]))
        let values = try await result(probe.nfts()); let value = try XCTUnwrap(values.first)
        XCTAssertEqual(value.thumbnailURL?.absoluteString, "https://media.invalid/cache.png")
        XCTAssertEqual(value.media?.first?.normalizedURL?.absoluteString, "https://ipfs.io/ipfs/art/original.png")
        XCTAssertEqual(value.media?.first?.format, "png")
        XCTAssertEqual(value.media?.first?.isImage, true)
    }

    func testTransportErrorCannotBeHiddenByAValidResponseBody() async throws {
        let probe = fixture()
        var reply = try AlchemyNftReply.json(["ownedNfts": [AlchemyNftPayloads.modernNft()]])
        reply.error = URLError(.networkConnectionLost)
        probe.queue.respond(.init(endpoint: .nfts), with: reply)
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }
}
