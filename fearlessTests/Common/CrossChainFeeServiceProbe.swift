import BigInt
import Foundation
import SSFExtrinsicKit
import SSFModels
@testable import SSFXCM

final class CrossChainFeeServiceProbe: XcmFeeEstimating, XcmDestinationFeeFetching, XcmChainsConfigFetching {
    struct Request {
        let source: String
        let symbol: String
        let destination: String
        let account: Data
        let amount: BigUInt
    }

    private let lock = NSLock()
    private var originContinuations: [CheckedContinuation<SSFExtrinsicKit.FeeExtrinsicResult, Never>?] = []
    private var destinationContinuations: [CheckedContinuation<Result<DestXcmFee, Error>, Never>?] = []
    private(set) var requests: [Request] = []
    var onOriginRequest: (() -> Void)?
    var onDestinationRequest: (() -> Void)?

    func estimateOriginalFee(
        fromChainId: String,
        assetSymbol: String,
        destChainId: String,
        destAccountId: Data,
        amount: BigUInt
    ) async -> SSFExtrinsicKit.FeeExtrinsicResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            requests.append(Request(
                source: fromChainId,
                symbol: assetSymbol,
                destination: destChainId,
                account: destAccountId,
                amount: amount
            ))
            originContinuations.append(continuation)
            lock.unlock()
            onOriginRequest?()
        }
    }

    func estimateFee(destinationChainId _: String, token _: String) async -> Result<DestXcmFee, Error> {
        await withCheckedContinuation { continuation in
            lock.lock(); destinationContinuations.append(continuation); lock.unlock()
            onDestinationRequest?()
        }
    }

    func finishOrigin(_ index: Int, _ result: SSFExtrinsicKit.FeeExtrinsicResult) {
        lock.lock(); let continuation = originContinuations[index]; originContinuations[index] = nil; lock.unlock()
        continuation?.resume(returning: result)
    }

    func finishDestination(_ index: Int, _ result: Result<DestXcmFee, Error>) {
        lock.lock()
        let continuation = destinationContinuations[index]
        destinationContinuations[index] = nil
        lock.unlock()
        continuation?.resume(returning: result)
    }

    func releaseRemaining() {
        lock.lock(); let origins = originContinuations; let destinations = destinationContinuations
        originContinuations = originContinuations.map { _ in nil }
        destinationContinuations = destinationContinuations.map { _ in nil }; lock.unlock()
        for continuation in origins { continuation?.resume(returning: .failure(CancellationError())) }
        for continuation in destinations { continuation?.resume(returning: .failure(CancellationError())) }
    }

    func estimateWeight(for _: String) async throws -> BigUInt { 1 }
    func getAvailableOriginalChains(
        assetSymbol _: String?, destinationChainId _: String?
    ) async throws -> [String] { [] }
    func getAvailableAssets(originalChainId _: String?, destinationChainId _: String?) async throws -> [String] { [] }
    func getAvailableDestinationChains(
        originalChainId _: String?, assetSymbol _: String?
    ) async throws -> [String] { [] }
}
