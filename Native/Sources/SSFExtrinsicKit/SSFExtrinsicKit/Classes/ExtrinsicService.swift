import Foundation
import IrohaCrypto
import RobinHood
import SSFCrypto
import SSFEraKit
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils

public typealias FeeExtrinsicResult = Result<RuntimeDispatchInfo, Error>
public typealias EstimateFeeClosure = (FeeExtrinsicResult) -> Void
public typealias EstimateFeeIndexedClosure = ([FeeExtrinsicResult]) -> Void

public typealias SubmitAndWatchExtrinsicResult = (
    result: Result<String, Error>,
    extrinsicHash: String?
)
public typealias SubmitExtrinsicResult = Result<String, Error>
public typealias ExtrinsicSubmitClosure = (SubmitExtrinsicResult) -> Void
public typealias ExtrinsicSubmitIndexedClosure = ([SubmitExtrinsicResult]) -> Void
public typealias ExtrinsicSubmitAndWatchClosure = (Result<String, Error>, _ extrinsicHash: String?)
    -> Void
// sourcery: AutoMockable
public protocol ExtrinsicServiceProtocol {
    func estimateFee(
        _ closure: @escaping ExtrinsicBuilderClosure,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EstimateFeeClosure
    )

    func estimateFee(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        runningIn queue: DispatchQueue,
        numberOfExtrinsics: Int,
        completion completionClosure: @escaping EstimateFeeIndexedClosure
    )

    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    )

    func submit(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        numberOfExtrinsics: Int,
        completion completionClosure: @escaping ExtrinsicSubmitIndexedClosure
    )

    func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitAndWatchClosure
    )

    /// The account that signs the service's extrinsics; nil when the service cannot tell.
    var senderAccountId: AccountId? { get }

    /// The chain's finalized head: its hash and number.
    func fetchFinalizedHead(
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<ExtrinsicFinalizedHead, Error>) -> Void
    )

    /// The sender's nonce in the state of block `blockHash` (`AccountNonceApi_account_nonce`): the number of its
    /// extrinsics included up to that block. Unlike `system_accountNextIndex`, it does not count the pool.
    func fetchSenderNonce(
        atBlockHash blockHash: String,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<UInt32, Error>) -> Void
    )

    /// Submits one extrinsic once `beforeSubmission` has accepted its draft. When it throws, nothing is submitted.
    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        beforeSubmission: @escaping ExtrinsicBeforeSubmissionClosure,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    )
}

public final class ExtrinsicService {
    private let operationFactory: ExtrinsicOperationFactoryProtocol
    private let operationManager: OperationManagerProtocol
    private let accountId: AccountId

    /// - Parameter expectedGenesisHash: Genesis hash of the chain the extrinsics are meant for,
    ///   i.e. the catalog chain id of the chain `engine` is connected to. Every extrinsic is
    ///   signed against this hash; fee estimates and submissions fail when the node reports
    ///   another one.
    /// - Parameter eraOperationFactory: The era of every extrinsic. A tracked submission refuses an immortal one.
    public init(
        accountId: AccountId,
        chainFormat: SFChainFormat,
        cryptoType: CryptoType,
        runtimeRegistry: RuntimeCodingServiceProtocol,
        engine: JSONRPCEngine,
        expectedGenesisHash: String,
        operationManager: OperationManagerProtocol,
        eraOperationFactory: ExtrinsicEraOperationFactoryProtocol = MortalEraOperationFactory()
    ) {
        operationFactory = ExtrinsicOperationFactory(
            accountId: accountId,
            chainFormat: chainFormat,
            cryptoType: cryptoType,
            runtimeRegistry: runtimeRegistry,
            engine: engine,
            expectedGenesisHash: expectedGenesisHash,
            eraOperationFactory: eraOperationFactory
        )

        self.operationManager = operationManager
        self.accountId = accountId
    }
}

extension ExtrinsicService: ExtrinsicServiceProtocol {
    public func estimateFee(
        _ closure: @escaping ExtrinsicBuilderClosure,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EstimateFeeClosure
    ) {
        let wrapper = operationFactory.estimateFeeOperation(closure)

        wrapper.targetOperation.completionBlock = {
            queue.async {
                if let result = wrapper.targetOperation.result {
                    completionClosure(result)
                } else {
                    completionClosure(.failure(BaseOperationError.parentOperationCancelled))
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .blockAfter)
    }

    public func estimateFee(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        runningIn queue: DispatchQueue,
        numberOfExtrinsics: Int,
        completion completionClosure: @escaping EstimateFeeIndexedClosure
    ) {
        let wrapper = operationFactory.estimateFeeOperation(
            closure,
            numberOfExtrinsics: numberOfExtrinsics
        )

        wrapper.targetOperation.completionBlock = {
            queue.async {
                do {
                    let result = try wrapper.targetOperation.extractNoCancellableResultData()
                    completionClosure(result)
                } catch {
                    let result: [FeeExtrinsicResult] = Array(
                        repeating: .failure(error),
                        count: numberOfExtrinsics
                    )
                    completionClosure(result)
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .blockAfter)
    }

    public func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitAndWatchClosure
    ) {
        let wrapper: CompoundOperationWrapper<SubmitAndWatchExtrinsicResult> = operationFactory
            .submitAndWatch(closure, signer: signer)

        wrapper.targetOperation.completionBlock = {
            queue.async {
                if let result = wrapper.targetOperation.result {
                    switch result {
                    case let .success(submitAndWatchExtrinsicResult):
                        completionClosure(
                            submitAndWatchExtrinsicResult.result,
                            submitAndWatchExtrinsicResult.extrinsicHash
                        )
                    case .failure:
                        completionClosure(
                            .failure(BaseOperationError.parentOperationCancelled),
                            nil
                        )
                    }
                } else {
                    completionClosure(.failure(BaseOperationError.unexpectedDependentResult), nil)
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .blockAfter)
    }

    public func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    ) {
        let wrapper = operationFactory.submit(closure, signer: signer)

        wrapper.targetOperation.completionBlock = {
            queue.async {
                if let result = wrapper.targetOperation.result {
                    completionClosure(result)
                } else {
                    completionClosure(.failure(BaseOperationError.parentOperationCancelled))
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .blockAfter)
    }

    public func submit(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        numberOfExtrinsics: Int,
        completion completionClosure: @escaping ExtrinsicSubmitIndexedClosure
    ) {
        let wrapper = operationFactory.submit(
            closure,
            signer: signer,
            numberOfExtrinsics: numberOfExtrinsics
        )

        wrapper.targetOperation.completionBlock = {
            queue.async {
                do {
                    let operationResult = try wrapper.targetOperation
                        .extractNoCancellableResultData()
                    completionClosure(operationResult)
                } catch {
                    let results: [SubmitExtrinsicResult] = Array(
                        repeating: .failure(error),
                        count: numberOfExtrinsics
                    )
                    completionClosure(results)
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .blockAfter)
    }

    public var senderAccountId: AccountId? {
        accountId
    }

    public func fetchFinalizedHead(
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<ExtrinsicFinalizedHead, Error>) -> Void
    ) {
        enqueue(
            operationFactory.finalizedHeadOperation(),
            in: .transient,
            runningIn: queue,
            completion: completionClosure
        )
    }

    public func fetchSenderNonce(
        atBlockHash blockHash: String,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<UInt32, Error>) -> Void
    ) {
        enqueue(
            operationFactory.senderNonceOperation(atBlockHash: blockHash),
            in: .transient,
            runningIn: queue,
            completion: completionClosure
        )
    }

    public func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        beforeSubmission: @escaping ExtrinsicBeforeSubmissionClosure,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    ) {
        enqueue(
            operationFactory.submit(closure, signer: signer, beforeSubmission: beforeSubmission),
            in: .blockAfter,
            runningIn: queue,
            completion: completionClosure
        )
    }

    private func enqueue<T>(
        _ wrapper: CompoundOperationWrapper<T>,
        in mode: OperationMode,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<T, Error>) -> Void
    ) {
        wrapper.targetOperation.completionBlock = {
            queue.async {
                completionClosure(
                    wrapper.targetOperation.result ?? .failure(BaseOperationError.parentOperationCancelled)
                )
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: mode)
    }
}
