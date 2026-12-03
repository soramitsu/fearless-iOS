import SSFModels
import XCTest
@testable import fearless

final class StakingMainRewardAssetContractTests: XCTestCase {
    func testNoSelectedAssetClearsRewardAsset() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardChainAsset()
        fixture.interactor.selectedChainAsset = nil; fixture.interactor.provideRewardChainAsset()
        XCTAssertNil(fixture.interactor.rewardChainAsset)
        XCTAssertEqual(fixture.output.rewardAssets.count, 2)
    }

    func testNormalRelayUsesItsOwnAssetWithoutCatalogLookup() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.provideRewardChainAsset()
        XCTAssertEqual(fixture.interactor.rewardChainAsset, fixture.asset)
        XCTAssertTrue(fixture.catalog.completions.isEmpty)
    }

    func testSoraResolvesItsSeparateRewardAsset() throws {
        let fixture = try soraFixture(); let reward = rewardAsset()
        fixture.interactor.provideRewardChainAsset()
        try XCTUnwrap(fixture.catalog.completions.last)(.success([reward]))
        fixture.flush(); XCTAssertEqual(fixture.interactor.rewardChainAsset, reward)
    }

    func testEmptyRewardCatalogFallsBackToSelectedStakeAsset() throws {
        let fixture = try soraFixture(); fixture.interactor.provideRewardChainAsset()
        try XCTUnwrap(fixture.catalog.completions.last)(.success([]))
        fixture.flush(); XCTAssertEqual(fixture.interactor.rewardChainAsset, fixture.interactor.selectedChainAsset)
    }

    func testInitialRewardCatalogFailureDoesNotInventRewardAsset() throws {
        let fixture = try soraFixture(); fixture.interactor.provideRewardChainAsset()
        try XCTUnwrap(fixture.catalog.completions.last)(.failure(fixture.failure))
        fixture.flush(); XCTAssertNil(fixture.interactor.rewardChainAsset)
    }

    func testUnknownRewardCatalogResultDoesNotInventRewardAsset() throws {
        let fixture = try soraFixture(); fixture.interactor.provideRewardChainAsset()
        try XCTUnwrap(fixture.catalog.completions.last)(nil)
        fixture.flush(); XCTAssertNil(fixture.interactor.rewardChainAsset)
    }

    func testOldRewardAssetResponseCannotReplaceNewlySelectedChain() throws {
        let fixture = try soraFixture(); fixture.interactor.provideRewardChainAsset()
        let old = try XCTUnwrap(fixture.catalog.completions.last)
        fixture.interactor.save(chainAsset: fixture.other); fixture.flush()
        old(.success([rewardAsset()])); fixture.flush()
        XCTAssertEqual(fixture.interactor.selectedChainAsset, fixture.other)
        XCTAssertEqual(fixture.interactor.rewardChainAsset, fixture.other)
    }

    func testEarlierRewardAssetLookupCannotOverwriteLatestLookup() throws {
        let fixture = try soraFixture(); fixture.interactor.provideRewardChainAsset()
        let old = try XCTUnwrap(fixture.catalog.completions.last)
        fixture.interactor.provideRewardChainAsset()
        let current = try XCTUnwrap(fixture.catalog.completions.last)
        current(.success([rewardAsset()])); fixture.flush()
        old(.success([])); fixture.flush()
        XCTAssertEqual(fixture.interactor.rewardChainAsset, rewardAsset())
    }

    func testRewardAssetResponseFromPreviousVisitCannotOverwriteReturnedChain() throws {
        let fixture = try soraFixture(); let original = try XCTUnwrap(fixture.interactor.selectedChainAsset)
        fixture.interactor.provideRewardChainAsset(); let old = try XCTUnwrap(fixture.catalog.completions.last)
        fixture.interactor.save(chainAsset: fixture.other); fixture.flush()
        fixture.interactor.save(chainAsset: original); fixture.flush()
        try XCTUnwrap(fixture.catalog.completions.last)(.success([rewardAsset()])); fixture.flush()
        old(.success([])); fixture.flush()
        XCTAssertEqual(fixture.interactor.rewardChainAsset, rewardAsset())
    }

    private func soraFixture() throws -> StakingMainFixture {
        let fixture = try StakingMainFixture()
        let asset = SoraRewardPipelineFixture.makeAsset(symbol: "XOR", id: "xor", precision: 18, offersStaking: true)
        fixture.settings.applySetupResult(.success(asset))
        fixture.interactor.setupSelectedAccountAndChainAsset()
        return fixture
    }

    private func rewardAsset() -> ChainAsset {
        SoraRewardPipelineFixture.makeAsset(symbol: "VAL", id: "val", precision: 12)
    }
}
