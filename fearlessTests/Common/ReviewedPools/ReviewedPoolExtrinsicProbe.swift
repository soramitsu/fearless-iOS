import BigInt
import Foundation
import XCTest
@testable import fearless

enum ReviewedPoolFixtureError: Error, Equatable { case remote, builder, signing }

final class ReviewedPoolExtrinsicProbe: ExtrinsicServiceProtocol {
    var estimates: [ReviewedPoolBuilderProbe] = []
    var submissions: [ReviewedPoolBuilderProbe] = []
    var fees: [BigUInt] = [7, 9]
    var failure: Error?
    var submitResult: SubmitExtrinsicResult = .success("0xreviewed-pool")
    var onEstimate: ((Int) -> Void)?
    var holdEstimate: Int?
    var pendingFee: EstimateFeeClosure?
    var queues: [String] = []
    var signers: [SigningWrapperProtocol] = []

    func estimateFee(_ closure: @escaping ExtrinsicBuilderClosure, runningIn queue: DispatchQueue, completion: @escaping EstimateFeeClosure) {
        let builder = ReviewedPoolBuilderProbe()
        queues.append(queue.label)
        do { _ = try closure(builder) } catch { completion(.failure(error)); return }
        estimates.append(builder)
        onEstimate?(estimates.count)
        if holdEstimate == estimates.count {
            pendingFee = completion; return
        }
        finishFee(completion)
    }

    func releaseFee() {
        let completion = pendingFee; pendingFee = nil
        if let completion {
            finishFee(completion)
        }
    }

    private func finishFee(_ completion: EstimateFeeClosure) {
        if let failure {
            completion(.failure(failure)); return
        }
        completion(.success(RuntimeDispatchInfo(feeValue: fees[min(estimates.count - 1, fees.count - 1)])))
    }

    func submit(_ closure: @escaping ExtrinsicBuilderClosure, signer: SigningWrapperProtocol, runningIn queue: DispatchQueue, completion: @escaping ExtrinsicSubmitClosure) {
        let builder = ReviewedPoolBuilderProbe()
        queues.append(queue.label)
        do { _ = try closure(builder) } catch { completion(.failure(error)); return }
        submissions.append(builder); signers.append(signer); completion(submitResult)
    }

    func estimateFee(_: @escaping ExtrinsicBuilderIndexedClosure, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion: @escaping EstimateFeeIndexedClosure) {
        XCTFail("Liquidity must use one atomic extrinsic"); completion([])
    }

    func submit(_: @escaping ExtrinsicBuilderIndexedClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion: @escaping ExtrinsicSubmitIndexedClosure) {
        XCTFail("Liquidity must use one atomic extrinsic"); completion([])
    }

    func submitAndWatch(_: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue, completion: @escaping ExtrinsicSubmitAndWatchClosure) {
        XCTFail("Unexpected watch request"); completion(.failure(ReviewedPoolFixtureError.remote), nil)
    }
}
