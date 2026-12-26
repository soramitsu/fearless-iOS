import XCTest
@testable import fearless

@MainActor
final class MainNftRequestOwnershipTests: MainNftInteractorTestCase {
    typealias Model = MainNftContractModels

    private func race(
        update: (MainNftInteractorFixture) -> Void,
        staleFailure: Bool,
        newChainId: String = "1"
    ) async throws -> MainNftInteractorFixture {
        let value = fixture()
        value.perform { value.interactor?.initialSetup() }
        let oldNfts = try await nftRequest(value)
        oldNfts.resolve(.success([Model.nft("old")]))
        let oldCollections = try await collectionRequest(value)
        value.perform { update(value) }
        let newNfts = try await nftRequest(value, 1)
        newNfts.resolve(.success([Model.nft("new", chain: Model.chain(newChainId))]))
        let newCollections = try await collectionRequest(value, 1)
        newCollections.resolve(.success([Model.collection("New", chain: Model.chain(newChainId))]))
        await fulfillment(of: [value.output.delivery(0)], timeout: 5)
        let oldResult: Result<[NFTCollection], Error> = staleFailure
            ? .failure(MainNftProbeError.controlled) : .success([Model.collection("Old")])
        oldCollections.resolve(oldResult)
        await value.drain(in: self)
        return value
    }

    private func assertOnlyCurrentDelivery(
        _ value: MainNftInteractorFixture, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(value.output.deliveries.count, 1, file: file, line: line)
        XCTAssertEqual(
            value.output.deliveries.first?.first?.nfts?.compactMap(\.tokenId), ["new"], file: file, line: line
        )
        XCTAssertEqual(value.output.deliveries.last?.first?.name, "New", file: file, line: line)
    }

    func testOlderWalletSuccessCannotReplaceCurrentWalletCollections() async throws {
        let value = try await race(update: {
            $0.interactor?.processSelectedAccountChanged(event: SelectedAccountChanged(account: Model.wallet("second")))
        }, staleFailure: false)
        assertOnlyCurrentDelivery(value)
    }

    func testOlderWalletFailureCannotClearCurrentWalletCollections() async throws {
        let value = try await race(update: {
            $0.interactor?.processSelectedAccountChanged(event: SelectedAccountChanged(account: Model.wallet("second")))
        }, staleFailure: true)
        assertOnlyCurrentDelivery(value)
    }

    func testOlderChainSelectionSuccessCannotReplaceCurrentSelection() async throws {
        let value = try await race(
            update: { $0.interactor?.didSelect(chains: [Model.chain("137")]) },
            staleFailure: false, newChainId: "137"
        )
        assertOnlyCurrentDelivery(value)
    }

    func testOlderFilterSelectionSuccessCannotReplaceCurrentSelection() async throws {
        let value = try await race(update: {
            $0.interactor?.applyFilters(Model.filters(spam: true, airdrop: true))
        }, staleFailure: false)
        assertOnlyCurrentDelivery(value)
    }

    func testOlderRefreshSuccessCannotReplaceNewerRefresh() async throws {
        let value = try await race(update: { $0.interactor?.fetchData() }, staleFailure: false)
        assertOnlyCurrentDelivery(value)
    }

    func testOlderRefreshFailureCannotClearNewerRefresh() async throws {
        let value = try await race(update: { $0.interactor?.fetchData() }, staleFailure: true)
        assertOnlyCurrentDelivery(value)
    }

    func testWalletChangeBetweenStagesNeverCreatesDuplicateCurrentWalletCollectionRequests() async throws {
        let value = fixture()
        value.perform { value.interactor?.initialSetup() }
        let oldNfts = try await nftRequest(value)
        value.perform {
            value.interactor?.processSelectedAccountChanged(
                event: SelectedAccountChanged(account: Model.wallet("second"))
            )
        }
        let newNfts = try await nftRequest(value, 1)
        newNfts.resolve(.success([]))
        let currentCollections = try await collectionRequest(value)
        currentCollections.resolve(.success([]))
        await fulfillment(of: [value.output.delivery(0)], timeout: 5)
        value.service.finishCollectionsAutomatically([])
        oldNfts.resolve(.success([]))
        await value.drain(in: self)
        XCTAssertEqual(oldNfts.wallet.metaId, Model.wallet().metaId)
        XCTAssertEqual(newNfts.wallet.metaId, Model.wallet("second").metaId)
        let currentRequests = value.service.collections.filter { $0.wallet.metaId == Model.wallet("second").metaId }
        XCTAssertEqual(currentRequests.count, 1, "An obsolete fetch may stop or continue with its original wallet")
    }

    func testChainChangeBetweenStagesNeverCreatesDuplicateCurrentChainCollectionRequests() async throws {
        let value = fixture(chains: [Model.chain("1")])
        value.perform { value.interactor?.initialSetup() }
        let oldNfts = try await nftRequest(value)
        value.perform { value.interactor?.didSelect(chains: [Model.chain("137")]) }
        let newNfts = try await nftRequest(value, 1)
        newNfts.resolve(.success([]))
        let currentCollections = try await collectionRequest(value)
        currentCollections.resolve(.success([]))
        await fulfillment(of: [value.output.delivery(0)], timeout: 5)
        value.service.finishCollectionsAutomatically([])
        oldNfts.resolve(.success([]))
        await value.drain(in: self)
        XCTAssertEqual(oldNfts.chains?.map(\.chainId), ["1"])
        XCTAssertEqual(newNfts.chains?.map(\.chainId), ["137"])
        let currentRequests = value.service.collections.filter { $0.chains?.map(\.chainId) == ["137"] }
        XCTAssertEqual(currentRequests.count, 1, "An obsolete fetch may stop or continue with its original chains")
    }
}
