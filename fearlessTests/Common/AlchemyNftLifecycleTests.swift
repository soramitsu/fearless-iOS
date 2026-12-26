import Foundation
import XCTest
@testable import fearless

final class AlchemyNftLifecycleTests: AlchemyNftTestCase {
    func testHeldCollectionResponseCompletesWithMappedDataAfterRelease() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .collections), with: .json([
            "contracts": [AlchemyNftPayloads.collection()], "totalCount": 1
        ], gate: gate))
        let attempt = probe.collections()
        await fulfillment(of: [gate.started], timeout: 2)
        gate.release()
        let values = try await result(attempt)
        XCTAssertEqual(values.first?.address, AlchemyNftFixture.contract)
        XCTAssertEqual(values.first?.displayName, "Gallery")
        XCTAssertEqual(probe.logger.errorCount, 0)
    }

    func testCancelledOwnedRequestCannotPublishLateSuccess() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.legacyNft()]
        ], gate: gate))
        let attempt = probe.nfts()
        await fulfillment(of: [gate.started], timeout: 2)
        attempt.cancel(); gate.release()
        do {
            _ = try await result(attempt)
            XCTFail("Cancellation must prevent late owned assets from being published")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testCancelledContractPageCannotPublishLateSuccess() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .page, address: AlchemyNftFixture.contract), with: .json([
            "nfts": [AlchemyNftPayloads.legacyNft()], "nextToken": "0x2b"
        ], gate: gate))
        let attempt = probe.page()
        await fulfillment(of: [gate.started], timeout: 2)
        attempt.cancel(); gate.release()
        do {
            _ = try await result(attempt)
            XCTFail("Cancellation must prevent a stale page and cursor from being published")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testCancelledOwnerLookupCannotPublishLateSuccess() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(
            .init(endpoint: .owners, address: AlchemyNftFixture.contract, token: "42"),
            with: .json(["owners": [AlchemyNftFixture.owner]], gate: gate)
        )
        let attempt = probe.owners()
        await fulfillment(of: [gate.started], timeout: 2)
        attempt.cancel(); gate.release()
        do {
            _ = try await result(attempt)
            XCTFail("Cancellation must prevent stale ownership from being published")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testConcurrentWalletResponsesStayWithTheirOwnersWhenReordered() async throws {
        let probe = fixture(); let gate = AlchemyNftGate()
        try probe.queue.respond(.init(endpoint: .nfts), with: .json([
            "ownedNfts": [AlchemyNftPayloads.legacyNft(id: "11")]
        ], gate: gate))
        try probe.queue.respond(
            .init(endpoint: .nfts, address: AlchemyNftFixture.otherOwner),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: "22")]])
        )
        let first = probe.nfts()
        await fulfillment(of: [gate.started], timeout: 2)
        let second = try await result(probe.nfts(wallet: AlchemyNftFixture.wallet(account: Data(
            repeating: 0x22,
            count: 20
        ))))
        XCTAssertEqual(second.compactMap(\.tokenId), ["22"])
        gate.release()
        let original = try await result(first)
        XCTAssertEqual(original.compactMap(\.tokenId), ["11"])
        XCTAssertEqual(probe.logger.errorCount, 0)
    }
}
