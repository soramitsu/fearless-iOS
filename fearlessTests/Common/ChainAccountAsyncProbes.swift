import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ChainAccountAsyncGate<Value> {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Value, Error>?] = []
    private var ended = false
    var onRequest: ((Int) -> Void)?
    func fetch() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if ended {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            let index = continuations.count
            continuations.append(continuation)
            lock.unlock()
            onRequest?(index)
        }
    }

    func resolve(_ index: Int, _ result: Result<Value, Error>) {
        lock.lock()
        guard continuations.indices.contains(index), let continuation = continuations[index] else {
            lock.unlock()
            XCTFail("Expected an outstanding account data request at index \(index)")
            return
        }
        continuations[index] = nil
        lock.unlock()
        continuation.resume(with: result)
    }

    func finish() {
        lock.lock()
        ended = true
        let pending = continuations
        continuations = continuations.map { _ in nil }
        lock.unlock()
        pending.forEach { $0?.resume(throwing: CancellationError()) }
    }
}

final class ChainAccountLocksProbe: BalanceLocksFetching {
    enum Kind { case total, asset }
    let kind: Kind
    let gate = ChainAccountAsyncGate<Decimal>()
    init(_ kind: Kind) { self.kind = kind }
    func fetchTotalLocks(for _: AccountId, currencyId _: CurrencyId?) async throws -> Decimal {
        kind == .total ? try await gate.fetch() : 11
    }

    func fetchAssetLocks(for _: AccountId, currencyId _: CurrencyId?) async throws -> Decimal {
        kind == .asset ? try await gate.fetch() : 22
    }

    func fetchStakingLocks(for _: AccountId) async throws -> StakingLocks { throw CancellationError() }
    func fetchNominationPoolLocks(for _: AccountId) async throws -> StakingLocks { throw CancellationError() }
    func fetchGovernanceLocks(for _: AccountId) async throws -> Decimal { 0 }
    func fetchCrowdloanLocks(for _: AccountId) async throws -> Decimal { 0 }
    func fetchVestingLocks(for _: AccountId, currencyId _: CurrencyId?) async throws -> Decimal { 0 }
    func fetchAssetFrozen(for _: AccountId, currencyId _: CurrencyId?) async throws -> Decimal { 0 }
    func fetchAssetBlocked(for _: AccountId, currencyId _: CurrencyId?) async throws -> Decimal { 0 }
}

final class ChainAccountRemoteProbe: AccountInfoRemoteService {
    let gate = ChainAccountAsyncGate<AccountInfo?>()
    func fetchAccountInfo(for _: ChainAsset, wallet _: MetaAccountModel) async throws -> AccountInfo? {
        try await gate.fetch()
    }

    func fetchAccountInfos(
        for _: ChainModel,
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] { [:] }
}
