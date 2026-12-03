import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ChainAccountDataCatalogExportTests: XCTestCase {
    func testCurrentCatalogPublishesCuratedCurrentAsset() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.catalog.completions[0](.success([fixture.asset]))
        XCTAssertEqual(fixture.interactor.availableChainAssets.map(\.chainAssetId), [fixture.asset.chainAssetId])
        XCTAssertEqual(fixture.output.catalogs.last?.map(\.chainAssetId), [fixture.asset.chainAssetId])
    }

    func testCurrentCatalogErrorSettlesEmptyChoices() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.catalog.completions[0](.failure(URLError(.timedOut)))
        XCTAssertTrue(fixture.interactor.availableChainAssets.isEmpty)
        XCTAssertEqual(fixture.output.catalogs.last?.count, 0)
    }

    func testNilCatalogResultStillSettlesEmptyChoices() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.catalog.completions[0](nil)
        XCTAssertEqual(fixture.output.catalogs.last?.count, 0)
    }

    func testCatalogDoesNotInferUnrelatedSameSymbolChainRelationship() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        let other = SendPresenterFixture.chainAsset(chainId: "unrelated", symbol: "TOK", precision: 2)
        fixture.catalog.completions[0](.success([other, fixture.asset]))
        XCTAssertEqual(fixture.interactor.availableChainAssets.map(\.chainAssetId), [fixture.asset.chainAssetId])
    }

    func testWalletReplacementRefetchesWalletFilteredCatalog() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(fixture.catalog.completions.count, 2)
    }

    func testOldWalletCatalogCannotPopulateCurrentChoices() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.catalog.completions[0](.success([fixture.asset]))
        XCTAssertFalse(fixture.output.catalogs.contains { !$0.isEmpty })
    }

    func testNewWalletCatalogCanStillPopulateCurrentChoices() throws {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        let completion = try XCTUnwrap(fixture.catalog.completions.dropFirst().first)
        completion(.success([fixture.asset]))
        XCTAssertEqual(fixture.output.catalogs.last?.map(\.chainAssetId), [fixture.asset.chainAssetId])
    }

    func testSameChainRefreshRejectsOldCatalogAndAcceptsCurrentCatalog() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.interactor.processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [fixture.asset.chain]))
        XCTAssertEqual(fixture.catalog.completions.count, 2)
        fixture.catalog.completions[0](.success([fixture.asset]))
        XCTAssertTrue(fixture.output.catalogs.isEmpty)
        fixture.catalog.completions[1](.success([fixture.asset]))
        XCTAssertEqual(fixture.interactor.availableChainAssets.map(\.chainAssetId), [fixture.asset.chainAssetId])
    }

    func testWalletChoicesAreClearedBeforeReplacementContextIsPublished() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.catalog.completions[0](.success([fixture.asset]))
        fixture.output.onWallet = { XCTAssertTrue(fixture.interactor.availableChainAssets.isEmpty) }
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.output.onWallet = nil
        XCTAssertTrue(fixture.interactor.availableChainAssets.isEmpty)
        fixture.catalog.completions[1](.success([fixture.asset]))
        XCTAssertEqual(fixture.interactor.availableChainAssets.map(\.chainAssetId), [fixture.asset.chainAssetId])
    }

    func testNativeExportProviderUsesWalletRootNamespace() throws {
        let fixture = ChainAccountDataFixture()
        let address = try XCTUnwrap(fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())
        fixture.interactor.getAvailableExportOptions(for: address)
        XCTAssertEqual(fixture.exports.requests.count, 1)
        XCTAssertEqual(fixture.exports.requests.first?.wallet.metaId, fixture.wallet.metaId)
        XCTAssertNil(fixture.exports.requests.first?.accountId)
        XCTAssertEqual(fixture.exports.requests.first?.isEthereum, false)
        XCTAssertEqual(fixture.output.exports.last, [.seed])
    }

    func testDedicatedExportProviderUsesExactDedicatedAccountNamespace() throws {
        let fixture = ChainAccountDataFixture()
        let account = ChainAccountModel(
            chainId: fixture.asset.chain.chainId,
            accountId: Data(repeating: 0x77, count: 32),
            publicKey: Data(repeating: 0x77, count: 32),
            cryptoType: 0,
            ethereumBased: false
        )
        let wallet = fixture.wallet.replacingChainAccounts([account]); fixture.select(wallet)
        let address = try XCTUnwrap(wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())
        fixture.interactor.getAvailableExportOptions(for: address)
        XCTAssertEqual(fixture.exports.requests.first?.accountId, account.accountId)
        XCTAssertEqual(fixture.exports.requests.first?.wallet.metaId, wallet.metaId)
        XCTAssertEqual(fixture.output.exports.last, [.seed])
    }

    func testUnknownAddressUsesExistingKeystoreFallbackWithoutReadingOtherKeys() {
        let fixture = ChainAccountDataFixture()
        fixture.interactor.getAvailableExportOptions(for: "missing")
        XCTAssertTrue(fixture.exports.requests.isEmpty)
        XCTAssertEqual(fixture.output.exports.last, [.keystore])
    }

    func testUniversalChainDoesNotOfferSubstrateKeyExports() {
        let fixture = ChainAccountDataFixture()
        fixture.interactor.chainAsset = SendPresenterFixture.chainAsset(
            chainId: UniversalWalletRegistry.solanaMainnet.chainId, symbol: "SOL", precision: 9
        )
        fixture.interactor.getAvailableExportOptions(for: "any-address")
        XCTAssertTrue(fixture.exports.requests.isEmpty)
        XCTAssertEqual(fixture.output.exports.last, [])
    }

    func testClaimIsUnavailableWithoutLegacyCrowdloanEvidence() {
        let fixture = ChainAccountDataFixture()
        XCTAssertFalse(fixture.interactor.checkIsClaimAvailable())
    }
}
