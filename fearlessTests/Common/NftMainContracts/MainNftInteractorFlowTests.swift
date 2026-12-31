import SSFModels
import XCTest
@testable import fearless

@MainActor
final class MainNftInteractorFlowTests: MainNftInteractorTestCase {
    typealias Model = MainNftContractModels

    func testFetchBeforeInitialSetupDoesNotStartServiceWork() async {
        let value = fixture()
        value.perform { value.interactor?.fetchData() }
        await value.drain(in: self)
        XCTAssertTrue(value.service.nfts.isEmpty)
        XCTAssertTrue(value.service.collections.isEmpty)
        XCTAssertTrue(value.output.deliveries.isEmpty)
    }

    func testInitialSetupRegistersOnceAndRepeatedSetupDoesNotFetchAgain() async throws {
        let value = fixture()
        value.perform { value.interactor?.initialSetup() }
        value.perform { value.interactor?.initialSetup() }
        let nft = try await nftRequest(value)
        nft.resolve(.success([]))
        let collection = try await collectionRequest(value)
        collection.resolve(.success([]))
        await value.drain(in: self)
        XCTAssertEqual(value.events.registrations, 1)
        XCTAssertEqual(value.service.nfts.count, 1)
        XCTAssertEqual(value.service.collections.count, 1)
        XCTAssertEqual(value.output.deliveries.count, 1)
    }

    func testInitialFetchUsesSelectedWalletAndAllChainsByDefault() async throws {
        let value = fixture()
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.wallet.metaId, Model.wallet().metaId)
        XCTAssertEqual(value.service.collections.first?.wallet.metaId, Model.wallet().metaId)
        XCTAssertNil(value.service.nfts.first?.chains)
        XCTAssertNil(value.service.collections.first?.chains)
    }

    func testFetchPassesOnlySelectedExclusionFiltersToBothStages() async throws {
        let value = fixture(filters: Model.filters(spam: true, airdrop: false))
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.filters.map(\.id), ["SPAM"])
        XCTAssertEqual(value.service.collections.first?.filters.map(\.id), ["SPAM"])
    }

    func testNoSelectedFiltersSendsEmptyExclusionLists() async throws {
        let value = fixture(filters: Model.filters(spam: false, airdrop: false))
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.filters.count, 0)
        XCTAssertEqual(value.service.collections.first?.filters.count, 0)
    }

    func testSelectedChainsArePassedToBothFetchStages() async throws {
        let value = fixture(chains: [Model.chain("137")])
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.chains?.map(\.chainId), ["137"])
        XCTAssertEqual(value.service.collections.first?.chains?.map(\.chainId), ["137"])
    }

    func testChainSelectionBeforeReadinessUpdatesNextFetchWithoutStartingOne() async throws {
        let value = fixture()
        value.perform { value.interactor?.didSelect(chains: [Model.chain("137")]) }
        XCTAssertTrue(value.service.nfts.isEmpty)
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.chains?.map(\.chainId), ["137"])
    }

    func testFiltersAppliedBeforeReadinessUpdateNextFetchWithoutStartingOne() async throws {
        let value = fixture()
        value.perform { value.interactor?.applyFilters(Model.filters(spam: false, airdrop: true)) }
        XCTAssertTrue(value.service.nfts.isEmpty)
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.filters.map(\.id), ["AIRDROPS"])
    }

    func testAccountChangeBeforeReadinessSelectsWalletForInitialFetch() async throws {
        let value = fixture()
        value.perform {
            value.interactor?.processSelectedAccountChanged(
                event: SelectedAccountChanged(account: Model.wallet("second"))
            )
        }
        XCTAssertTrue(value.service.nfts.isEmpty)
        try await fetch(value, nfts: [], collections: [])
        XCTAssertEqual(value.service.nfts.first?.wallet.metaId, Model.wallet("second").metaId)
    }

    func testAppearanceDefaultsToCollectionsAndPersistsExplicitSelection() async {
        let value = fixture()
        XCTAssertEqual(value.interactor?.showNftsLikeCollection, true)
        value.interactor?.showNftsLikeCollection = false
        XCTAssertEqual(value.interactor?.showNftsLikeCollection, false)
        XCTAssertEqual(value.settings.bool(for: NftAppearanceKeys.showNftsLikeCollection.rawValue), false)
        value.interactor?.showNftsLikeCollection = true
        XCTAssertEqual(value.interactor?.showNftsLikeCollection, true)
        await value.drain(in: self)
        XCTAssertTrue(value.service.nfts.isEmpty)
    }

    func testNftFailureLogsAndDeliversEmptyCollectionsOnMainThread() async throws {
        let value = fixture()
        value.perform { value.interactor?.initialSetup() }
        let nft = try await nftRequest(value)
        nft.resolve(.failure(MainNftProbeError.controlled))
        await fulfillment(of: [value.output.delivery(0)], timeout: 5)
        await value.drain(in: self)
        XCTAssertEqual(value.output.errorCount, 1)
        XCTAssertEqual(value.output.deliveries.count, 1)
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
        XCTAssertEqual(value.output.mainThreadFlags, [true])
        XCTAssertTrue(value.service.collections.isEmpty)
    }

    func testCollectionFailureLogsAndDeliversEmptyCollectionsOnMainThread() async throws {
        let value = fixture()
        value.perform { value.interactor?.initialSetup() }
        let nft = try await nftRequest(value)
        nft.resolve(.success([Model.nft("1")]))
        let collection = try await collectionRequest(value)
        collection.resolve(.failure(MainNftProbeError.controlled))
        await fulfillment(of: [value.output.delivery(0)], timeout: 5)
        await value.drain(in: self)
        XCTAssertEqual(value.output.errorCount, 1)
        XCTAssertEqual(value.output.deliveries.count, 1)
        XCTAssertEqual(value.output.deliveries.first?.count, 0)
        XCTAssertEqual(value.output.mainThreadFlags, [true])
    }
}

@MainActor
final class MainNftTaskBarrierTests: XCTestCase {
    func testInheritedTokenWaitsForBothServiceStagesWithAWeaklyCapturedLiveOwner() async throws {
        let service = MainNftControlledService()
        let owner = MainNftOutputProbe()
        let completion = MainNftTaskCompletion()
        let task = MainNftTaskContext.$lifetime.withValue(MainNftTaskLifetime(completion)) {
            Task { [weak owner] in
                do {
                    _ = try await service.fetchNfts(
                        for: MainNftContractModels.wallet(), excludeFilters: [], chains: nil
                    )
                    _ = try await service.fetchCollections(
                        for: MainNftContractModels.wallet(), excludeFilters: [], chains: nil
                    )
                    owner?.didReceive(collections: [])
                } catch {
                    XCTFail("Controlled barrier task unexpectedly failed: \(error)")
                }
            }
        }
        do {
            await fulfillment(of: [service.nftStarted(0)], timeout: 5)
            XCTAssertFalse(completion.isFinished)
            XCTAssertTrue(try XCTUnwrap(service.nfts.first).resolve(.success([])))
            await fulfillment(of: [service.collectionStarted(0)], timeout: 5)
            XCTAssertFalse(completion.isFinished)
            XCTAssertTrue(try XCTUnwrap(service.collections.first).resolve(.success([])))
            await task.value
            await fulfillment(of: [completion.finished], timeout: 5)
            XCTAssertTrue(completion.isFinished)
            XCTAssertEqual(owner.deliveries.count, 1)
            XCTAssertEqual(service.untrackedCount, 0)
        } catch {
            service.close()
            await task.value
            throw error
        }
        service.close()
    }
}
