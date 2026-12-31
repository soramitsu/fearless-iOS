import Foundation
import SSFModels
import XCTest
@testable import fearless

// Task-local bindings are copied into Task.init work and released when that work completes.
// This barrier keeps the interactor alive; it does not rely on a strong self capture.
final class MainNftTaskCompletion: @unchecked Sendable {
    let finished = XCTestExpectation(description: "Tracked NFT task completed")
    let cleanupFinished = XCTestExpectation(description: "Tracked NFT task completed after cleanup")
    private let lock = NSLock()
    private var completed = false
    var isFinished: Bool { lock.withLock { completed } }

    func complete() {
        lock.withLock { completed = true }
        finished.fulfill()
        cleanupFinished.fulfill()
    }
}

final class MainNftTaskLifetime: @unchecked Sendable {
    private let completion: MainNftTaskCompletion
    init(_ completion: MainNftTaskCompletion) { self.completion = completion }
    deinit { completion.complete() }
}

enum MainNftTaskContext {
    @TaskLocal static var lifetime: MainNftTaskLifetime?
}

enum MainNftProbeError: Error {
    case controlled
    case closed
    case unexpected
}

final class MainNftRequest<Value> {
    let wallet: fearless.MetaAccountModel
    let filters: [NftCollectionFilter]
    let chains: [ChainModel]?
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(
        wallet: fearless.MetaAccountModel,
        filters: [NftCollectionFilter],
        chains: [ChainModel]?,
        continuation: CheckedContinuation<Value, Error>
    ) {
        self.wallet = wallet
        self.filters = filters
        self.chains = chains
        self.continuation = continuation
    }

    @discardableResult
    func resolve(_ result: Result<Value, Error>) -> Bool {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
        return pending != nil
    }
}

final class MainNftControlledService: NFTFetchingServiceProtocol {
    private let lock = NSLock()
    private var nftCalls: [MainNftRequest<[NFT]>] = []
    private var collectionCalls: [MainNftRequest<[NFTCollection]>] = []
    private var nftWaiters: [Int: XCTestExpectation] = [:]
    private var collectionWaiters: [Int: XCTestExpectation] = [:]
    private var automaticCollections: [NFTCollection]?
    private var closed = false
    private var unexpected = 0
    private var untracked = 0

    var nfts: [MainNftRequest<[NFT]>] { lock.withLock { nftCalls } }
    var collections: [MainNftRequest<[NFTCollection]>] { lock.withLock { collectionCalls } }
    var unexpectedCount: Int { lock.withLock { unexpected } }
    var untrackedCount: Int { lock.withLock { untracked } }

    func nftStarted(_ index: Int) -> XCTestExpectation {
        lock.withLock {
            let expectation = XCTestExpectation(description: "NFT request \(index) started")
            if nftCalls.indices.contains(index) {
                expectation.fulfill()
            } else {
                nftWaiters[index] = expectation
            }
            return expectation
        }
    }

    func collectionStarted(_ index: Int) -> XCTestExpectation {
        lock.withLock {
            let expectation = XCTestExpectation(description: "Collection request \(index) started")
            if collectionCalls.indices.contains(index) {
                expectation.fulfill()
            } else {
                collectionWaiters[index] = expectation
            }
            return expectation
        }
    }

    func fetchNfts(
        for wallet: fearless.MetaAccountModel,
        excludeFilters: [NftCollectionFilter],
        chains: [ChainModel]?
    ) async throws -> [NFT] {
        if MainNftTaskContext.lifetime == nil { lock.withLock { untracked += 1 } }
        return try await withCheckedThrowingContinuation { continuation in
            let call = MainNftRequest(
                wallet: wallet, filters: excludeFilters, chains: chains, continuation: continuation
            )
            let shouldClose = lock.withLock { () -> Bool in
                let index = nftCalls.count
                nftCalls.append(call)
                nftWaiters.removeValue(forKey: index)?.fulfill()
                return closed
            }
            if shouldClose { call.resolve(.failure(MainNftProbeError.closed)) }
        }
    }

    func fetchCollections(
        for wallet: fearless.MetaAccountModel,
        excludeFilters: [NftCollectionFilter],
        chains: [ChainModel]?
    ) async throws -> [NFTCollection] {
        if MainNftTaskContext.lifetime == nil { lock.withLock { untracked += 1 } }
        return try await withCheckedThrowingContinuation { continuation in
            let call = MainNftRequest(
                wallet: wallet, filters: excludeFilters, chains: chains, continuation: continuation
            )
            let state = lock.withLock { () -> (Bool, [NFTCollection]?) in
                let index = collectionCalls.count
                collectionCalls.append(call)
                collectionWaiters.removeValue(forKey: index)?.fulfill()
                return (closed, automaticCollections)
            }
            if state.0 {
                call.resolve(.failure(MainNftProbeError.closed))
            } else if let values = state.1 {
                call.resolve(.success(values))
            }
        }
    }

    func finishCollectionsAutomatically(_ values: [NFTCollection]) {
        let pending = lock.withLock { () -> [MainNftRequest<[NFTCollection]>] in
            automaticCollections = values
            return collectionCalls
        }
        pending.forEach { $0.resolve(.success(values)) }
    }

    func fetchCollectionNfts(
        collectionAddress _: String, chain _: ChainModel, nextId _: String?
    ) async throws -> NFTBatch {
        lock.withLock { unexpected += 1 }
        throw MainNftProbeError.unexpected
    }

    func fetchOwners(for _: String, tokenId _: String, chain _: ChainModel) async throws -> [String] {
        lock.withLock { unexpected += 1 }
        throw MainNftProbeError.unexpected
    }

    func close() {
        let pending = lock.withLock { () -> ([MainNftRequest<[NFT]>], [MainNftRequest<[NFTCollection]>]) in
            closed = true
            return (nftCalls, collectionCalls)
        }
        pending.0.forEach { $0.resolve(.failure(MainNftProbeError.closed)) }
        pending.1.forEach { $0.resolve(.failure(MainNftProbeError.closed)) }
    }
}
