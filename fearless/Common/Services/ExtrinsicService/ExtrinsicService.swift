import Foundation
import SSFUtils
import RobinHood
import IrohaCrypto
import SSFModels
import SSFRuntimeCodingService
import typealias SSFExtrinsicKit.ExtrinsicBeforeSubmissionClosure
import struct SSFExtrinsicKit.ExtrinsicFinalizedHead
import struct SSFExtrinsicKit.ExtrinsicSettlementReader
import enum SSFExtrinsicKit.ExtrinsicSubmissionTrackingError

typealias FeeExtrinsicResult = Result<RuntimeDispatchInfo, Error>
typealias EstimateFeeClosure = (FeeExtrinsicResult) -> Void
typealias EstimateFeeIndexedClosure = ([FeeExtrinsicResult]) -> Void

typealias SubmitExtrinsicResult = Result<String, Error>
typealias ExtrinsicSubmitClosure = (SubmitExtrinsicResult) -> Void
/// The id of the subscription to the extrinsic's status, and the extrinsic itself, 0x-prefixed.
typealias ExtrinsicSubmitAndWatchClosure = (Result<String, Error>, _ extrinsic: String?) -> Void

/// Signs and submits the extrinsics the app itself makes for an account, one at a time.
///
/// Both submissions pass the gate Substrate transfers pass: the extrinsic is recorded before it leaves the app, and
/// while the outcome of an earlier one of the account on the chain is unknown, of any kind and from any wallet, the
/// next is refused with a `PendingSendError` and nothing is signed. A submission that ends without an answer fails
/// with `PendingSendError.outcomeUnknown`, never as a failed extrinsic.
protocol ExtrinsicServiceProtocol {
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
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    )

    func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitAndWatchClosure
    )
}

final class ExtrinsicService {
    private let operationFactory: ExtrinsicOperationFactory
    private let operationManager: OperationManagerProtocol
    private let pendingSends: PendingSendJournal<SubstratePendingSendRecord>

    /// `genesisHash`, when given, is the genesis hash the caller already verified for this chain; extrinsics are signed
    /// against it instead of a fresh answer from the node.
    init(
        accountId: AccountId,
        chainFormat: ChainFormat,
        cryptoType: CryptoType,
        runtimeRegistry: RuntimeCodingServiceProtocol,
        engine: JSONRPCEngine,
        expectedGenesisHash: String? = nil,
        operationManager: OperationManagerProtocol,
        genesisHash: String? = nil,
        eraOperationFactory: ExtrinsicEraOperationFactoryProtocol = MortalEraOperationFactory(),
        pendingSends: PendingSendJournal<SubstratePendingSendRecord> = PendingSendJournals.substrate
    ) {
        operationFactory = ExtrinsicOperationFactory(
            accountId: accountId,
            chainFormat: chainFormat,
            cryptoType: cryptoType,
            runtimeRegistry: runtimeRegistry,
            engine: engine,
            expectedGenesisHash: expectedGenesisHash,
            pinnedGenesisHash: genesisHash,
            eraOperationFactory: eraOperationFactory
        )

        self.operationManager = operationManager
        self.pendingSends = pendingSends
    }

    /// The only way an extrinsic leaves this service. The work owns everything it needs, so a screen that goes away
    /// while it runs changes nothing about what is recorded.
    private func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: SigningWrapperProtocol,
        method: ExtrinsicSubmissionMethod,
        runningIn queue: DispatchQueue,
        completion: @escaping (Result<SubmittedExtrinsic, Error>) -> Void
    ) {
        let factory = operationFactory
        let runner = ExtrinsicOperationRunner(operationManager: operationManager)
        let journal = pendingSends
        Task {
            let result: Result<SubmittedExtrinsic, Error>
            do {
                // Without an account and a chain to hold, a lost answer could not stop the next extrinsic.
                guard let scope = factory.pendingSendScope else {
                    throw ExtrinsicSubmissionTrackingError.unsupported
                }
                let pendingSendGuard = SubstratePendingSendGuard(
                    journal: journal,
                    lookup: ExtrinsicSettlementLookup(
                        reader: ExtrinsicSettlementReader(engine: factory.engine),
                        sender: factory.accountId,
                        runner: runner
                    )
                )
                result = .success(try await pendingSendGuard.send(
                    scope: scope,
                    // A watched extrinsic is answered with a subscription id, which no receipt shows.
                    shownHash: { method == .submit ? $0.reply : nil }
                ) { beforeSubmission in
                    try await runner.run(factory.submissionOperation(
                        closure,
                        signer: signer,
                        method: method,
                        beforeSubmission: beforeSubmission
                    ))
                })
            } catch {
                result = .failure(error)
            }
            queue.async { completion(result) }
        }
    }
}

/// Runs operations and waits for their target's result.
private struct ExtrinsicOperationRunner {
    let operationManager: OperationManagerProtocol

    func run<Value>(_ wrapper: CompoundOperationWrapper<Value>) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            wrapper.targetOperation.completionBlock = {
                continuation.resume(
                    with: wrapper.targetOperation.result ?? .failure(BaseOperationError.parentOperationCancelled)
                )
            }
            operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
        }
    }
}

/// Reads through the connection the extrinsic is submitted on.
private struct ExtrinsicSettlementLookup: SubstratePendingSendLookup {
    let reader: ExtrinsicSettlementReader
    let sender: AccountId
    let runner: ExtrinsicOperationRunner

    func finalizedHead() async throws -> ExtrinsicFinalizedHead {
        try await runner.run(reader.finalizedHeadOperation())
    }

    func nonce(atBlockHash blockHash: String) async throws -> UInt32 {
        try await runner.run(reader.nonceOperation(of: sender, atBlockHash: blockHash))
    }
}

extension ExtrinsicService: ExtrinsicServiceProtocol {
    func estimateFee(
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

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
    }

    func estimateFee(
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

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
    }

    func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitAndWatchClosure
    ) {
        submit(closure, signer: signer, method: .submitAndWatch, runningIn: queue) { result in
            completionClosure(result.map(\.reply), try? result.get().extrinsic)
        }
    }

    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    ) {
        submit(closure, signer: signer, method: .submit, runningIn: queue) { result in
            completionClosure(result.map(\.reply))
        }
    }
}
