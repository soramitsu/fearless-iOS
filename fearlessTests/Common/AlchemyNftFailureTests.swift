import Foundation
import XCTest
@testable import fearless

final class AlchemyNftFailureTests: AlchemyNftTestCase {
    func testServerErrorCannotTurnAValidBodyIntoOwnedAssets() async throws {
        let probe = fixture()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.legacyNft()]
        ], status: 503))
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
        XCTAssertEqual(probe.queue.requests.count, 1)
    }

    func testMalformedJsonCannotProducePartiallyDecodedCollectionPage() async throws {
        let probe = fixture()
        probe.queue.respond(
            .init(endpoint: .page, address: AlchemyNftFixture.contract),
            with: AlchemyNftReply(body: Data("{\"nfts\":[".utf8))
        )
        do {
            _ = try await result(probe.page())
            XCTFail("A malformed collection page must be retried")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
        XCTAssertEqual(probe.logger.errorCount, 1)
    }

    func testTransportFailureAfterSuccessCannotReusePriorOwnerAssets() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: "7")]])
        )
        let first = try await result(probe.nfts())
        XCTAssertEqual(first.first?.tokenId, "7")
        probe.queue.respond(
            .init(endpoint: .nfts, address: AlchemyNftFixture.otherOwner),
            with: AlchemyNftReply(body: nil, error: URLError(.notConnectedToInternet))
        )
        let second = try await result(probe.nfts(wallet: AlchemyNftFixture.wallet(account: Data(
            repeating: 0x22,
            count: 20
        ))))
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
        XCTAssertEqual(
            probe.queue.requests.map(\.route.address),
            [AlchemyNftFixture.owner, AlchemyNftFixture.otherOwner]
        )
    }

    func testCollectionResponseMissingRequiredCountUsesErrorFallback() async throws {
        let probe = fixture()
        try probe.queue.respond(
            .init(endpoint: .collections),
            with: .json(["contracts": [AlchemyNftPayloads.collection()]])
        )
        let values = try await result(probe.collections())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }

    func testMalformedOwnerArrayCannotReuseEarlierOwners() async throws {
        let probe = fixture(); let route = AlchemyNftRoute(
            endpoint: .owners,
            address: AlchemyNftFixture.contract,
            token: "42"
        )
        try probe.queue.respond(route, with: .json(["owners": [AlchemyNftFixture.owner]]))
        let first = try await result(probe.owners())
        XCTAssertEqual(first, [AlchemyNftFixture.owner])
        try probe.queue.respond(route, with: .json(["owners": [123]]))
        let second = try await result(probe.owners())
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }

    func testMissingDataAndErrorIsNotAValidEmptyCollectionResponse() async throws {
        let probe = fixture()
        probe.queue.respond(.init(endpoint: .collections), with: AlchemyNftReply(body: nil))
        let values = try await result(probe.collections())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
    }
}
