import Foundation
import SSFModels
import XCTest
@testable import fearless

final class AlchemyNftSelectionTests: AlchemyNftTestCase {
    func testEmptyRepositoryReturnsNoNftsWithoutTransport() async throws {
        let probe = fixture(chains: [])
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertTrue(probe.queue.requests.isEmpty)
    }

    func testOnlyNftEnabledChainsAreFetched() async throws {
        let probe = fixture(chains: [AlchemyNftFixture.chain(), AlchemyNftFixture.chain("5", supported: false)])
        try probe.queue.respond(.init(endpoint: .nfts), with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft()]]))
        let values = try await result(probe.nfts(chains: []))
        XCTAssertEqual(values.map(\.chain.chainId), ["1"])
        XCTAssertEqual(probe.queue.requests.map(\.route.address), [AlchemyNftFixture.owner])
    }

    func testExplicitSelectionIntersectsSupportedChains() async throws {
        let ethereum = AlchemyNftFixture.chain()
        let polygon = AlchemyNftFixture.chain("137")
        let probe = fixture(chains: [ethereum, polygon, AlchemyNftFixture.chain("5", supported: false)])
        try probe.queue.respond(
            .init(endpoint: .nfts, host: "polygon-mainnet.g.alchemy.com"),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: "7")]])
        )
        let values = try await result(probe.nfts(chains: [polygon, AlchemyNftFixture.chain("5", supported: false)]))
        XCTAssertEqual(values.map(\.chain.chainId), ["137"])
        XCTAssertEqual(values.map(\.tokenId), ["7"])
        XCTAssertEqual(probe.queue.requests.count, 1)
    }

    func testDedicatedAccountIsScopedToItsChain() async throws {
        let probe = fixture(chains: [AlchemyNftFixture.chain(), AlchemyNftFixture.chain("137")])
        try probe.queue.respond(
            .init(endpoint: .nfts),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: "11")]])
        )
        try probe.queue.respond(
            .init(endpoint: .nfts, host: "polygon-mainnet.g.alchemy.com", address: AlchemyNftFixture.otherOwner),
            with: .json(["ownedNfts": [AlchemyNftPayloads.legacyNft(id: "137")]])
        )
        let values = try await result(probe.nfts(wallet: AlchemyNftFixture.wallet(dedicated: true)))
        XCTAssertEqual(Set(values.compactMap(\.tokenId)), ["11", "137"])
        XCTAssertEqual(
            Set(probe.queue.requests.map(\.route.address)),
            [AlchemyNftFixture.owner, AlchemyNftFixture.otherOwner]
        )
    }

    func testMissingWalletAccountThrowsBeforeOwnedNftRequest() async {
        let probe = fixture()
        do {
            _ = try await result(probe.nfts(wallet: AlchemyNftFixture.wallet(account: nil)))
            XCTFail("Missing account must not fabricate owned assets")
        } catch { XCTAssertFalse(error is AlchemyNftProbeError) }
        XCTAssertTrue(probe.queue.requests.isEmpty)
    }

    func testRepositoryFailureIsNotReportedAsAnEmptyWallet() async {
        let probe = fixture(); probe.repository.fail()
        do {
            _ = try await result(probe.collections())
            XCTFail("Expected repository failure")
        } catch { XCTAssertEqual(error as? AlchemyNftProbeError, .repository) }
        XCTAssertTrue(probe.queue.requests.isEmpty)
    }

    func testUnsupportedProviderChainDoesNotIssueNetworkRequest() async throws {
        let probe = fixture(chains: [AlchemyNftFixture.chain("987654321")])
        let values = try await result(probe.nfts())
        XCTAssertTrue(values.isEmpty)
        XCTAssertEqual(probe.logger.errorCount, 1)
        XCTAssertTrue(probe.queue.requests.isEmpty)
    }
}
