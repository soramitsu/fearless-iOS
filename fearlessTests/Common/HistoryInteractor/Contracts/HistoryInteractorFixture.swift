import RobinHood
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class HistoryInteractorFixture {
    let cache: HistoryCacheContext
    let service = HistoryPageService()
    let output = HistoryInteractorOutput()
    let events = HistoryInteractorEvents()
    let logger = HistoryInteractorLogger()
    let application = ApplicationHandler()
    let dependencies: HistoryInteractorDependencies
    let sut: WalletTransactionHistoryInteractor
    private var additionalCaches: [HistoryCacheContext] = []

    init(
        in test: XCTestCase,
        cached: AssetTransactionPageData? = HistoryInteractorModels.page(["cached"], next: "2"),
        wallet: MetaAccountModel = HistoryInteractorModels.wallet(),
        eventCenter: EventCenterProtocol? = nil
    ) throws {
        cache = try HistoryCacheContext(cached: cached)
        dependencies = HistoryInteractorDependencies(provider: cache.provider, service: service)
        let asset = try HistoryInteractorModels.chainAsset()
        let request = WalletHistoryRequest(assets: [asset.asset.id])
        sut = WalletTransactionHistoryInteractor(
            chain: asset.chain, asset: asset.asset, selectedAccount: wallet, dependencyContainer: dependencies,
            logger: logger, defaultFilter: request, selectedFilter: request, transactionsPerPage: 3,
            filters: HistoryInteractorModels.filters(.transfer), eventCenter: eventCenter ?? events,
            applicationHandler: application
        )
        test.addTeardownBlock { await self.close() }
    }

    func start(in test: XCTestCase) async {
        let page = test.expectation(description: "Interactor consumed initial repository result")
        let source = test.expectation(description: "Provider started remote cache refresh")
        output.onPage = { page.fulfill() }
        cache.source.onNextCall { source.fulfill() }
        sut.setup(with: output)
        await test.fulfillment(of: [page, source], timeout: 3)
        output.onPage = nil
        await cache.addWitness(in: test)
    }

    func loadCache(
        _ page: AssetTransactionPageData? = HistoryInteractorModels.page(["fresh"], next: "2"),
        in test: XCTestCase
    ) async throws {
        await start(in: test)
        try await cache.complete(.success(page), in: test)
    }

    func prepareReplacement(cached: AssetTransactionPageData? = nil) throws -> HistoryCacheContext {
        let next = try HistoryCacheContext(cached: cached)
        additionalCaches.append(next)
        dependencies.next = .init(dataProvider: next.provider, historyService: service)
        return next
    }

    func call(_ index: Int = 0) throws -> HistoryPageCall {
        try XCTUnwrap(service.calls.dropFirst(index).first)
    }

    func close() async {
        sut.eventCenter.remove(observer: sut)
        let notification = Notification(name: UIApplication.didEnterBackgroundNotification)
        application.delegate?.didReceiveDidEnterBackground?(notification: notification)
        await cache.close(observer: sut)
        for context in additionalCaches { await context.close(observer: sut) }
        service.calls.forEach { $0.cancel() }
    }
}

struct HistoryLoadingSnapshot {
    let kind: String
    let page: Pagination?
    let other: Pagination?
    let next: PaginationContext?
}

extension WalletTransactionHistoryDataState {
    var contractSnapshot: HistoryLoadingSnapshot {
        switch self {
        case .waitingCached: return .init(kind: "waiting", page: nil, other: nil, next: nil)
        case let .loading(page, previous): return .init(kind: "loading", page: page, other: previous, next: nil)
        case let .loaded(page, next): return .init(kind: "loaded", page: page, other: nil, next: next)
        case let .filtering(page, previous): return .init(kind: "filtering", page: page, other: previous, next: nil)
        case let .filtered(page, next): return .init(kind: "filtered", page: page, other: nil, next: next)
        }
    }
}
