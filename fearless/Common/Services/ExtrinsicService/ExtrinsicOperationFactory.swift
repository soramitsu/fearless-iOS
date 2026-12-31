import Foundation
import RobinHood
import SSFUtils
import IrohaCrypto
import SSFModels
import SSFRuntimeCodingService
import typealias SSFExtrinsicKit.ExtrinsicBeforeSubmissionClosure
import enum SSFExtrinsicKit.ExtrinsicSubmissionTrackingError
import struct SSFExtrinsicKit.ExtrinsicSubmissionDraft
import class SSFExtrinsicKit.VerifiedGenesisHashOperation

typealias ExtrinsicBuilderClosure = (ExtrinsicBuilderProtocol) throws -> (ExtrinsicBuilderProtocol)
typealias ExtrinsicBuilderIndexedClosure = (ExtrinsicBuilderProtocol, Int) throws -> (ExtrinsicBuilderProtocol)

/// What a caller outside `ExtrinsicService` may build: fee estimates and the genesis hash. Submissions are left out on
/// purpose. `ExtrinsicService` alone makes them, through the gate that records them.
protocol ExtrinsicOperationFactoryProtocol {
    func estimateFeeOperation(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int
    )
        -> CompoundOperationWrapper<[FeeExtrinsicResult]>

    func createGenesisBlockHashOperation() -> BaseOperation<String>
}

/// How the node is asked to take a signed extrinsic.
enum ExtrinsicSubmissionMethod {
    /// Answers with the extrinsic's hash.
    case submit
    /// Answers with the id of a subscription to the extrinsic's status.
    case submitAndWatch

    var name: String {
        switch self {
        case .submit:
            return RPCMethod.submitExtrinsic
        case .submitAndWatch:
            return "author_submitAndWatchExtrinsic"
        }
    }

    var timeout: Int {
        switch self {
        case .submit:
            return 10
        case .submitAndWatch:
            return 60
        }
    }
}

/// An extrinsic the node took.
struct SubmittedExtrinsic: Equatable {
    /// The hash, or the subscription id, the node answered with.
    let reply: String
    /// 0x-prefixed encoded extrinsic.
    let extrinsic: String
}

extension ExtrinsicOperationFactoryProtocol {
    func estimateFeeOperation(_ closure: @escaping ExtrinsicBuilderClosure)
        -> CompoundOperationWrapper<RuntimeDispatchInfo> {
        let wrapperClosure: ExtrinsicBuilderIndexedClosure = { builder, _ in
            try closure(builder)
        }

        let feeOperation = estimateFeeOperation(
            wrapperClosure,
            numberOfExtrinsics: 1
        )

        let resultMappingOperation = ClosureOperation<RuntimeDispatchInfo> {
            guard let result = try feeOperation.targetOperation.extractNoCancellableResultData().first else {
                throw BaseOperationError.unexpectedDependentResult
            }

            return try result.get()
        }

        resultMappingOperation.addDependency(feeOperation.targetOperation)

        return CompoundOperationWrapper(
            targetOperation: resultMappingOperation,
            dependencies: feeOperation.allOperations
        )
    }
}

final class ExtrinsicOperationFactory {
    let accountId: AccountId
    let cryptoType: CryptoType
    let chainFormat: ChainFormat
    let runtimeRegistry: RuntimeCodingServiceProtocol
    let engine: JSONRPCEngine
    /// A genesis hash the caller has already checked against the chain it means, such as the catalog chain id. When
    /// set, extrinsics are signed against it and block 0 is not asked again: a second answer could come from another
    /// node than the one that was checked.
    let expectedGenesisHash: String?
    let pinnedGenesisHash: String?
    let eraOperationFactory: ExtrinsicEraOperationFactoryProtocol

    init(
        accountId: AccountId,
        chainFormat: ChainFormat,
        cryptoType: CryptoType,
        runtimeRegistry: RuntimeCodingServiceProtocol,
        engine: JSONRPCEngine,
        expectedGenesisHash: String? = nil,
        pinnedGenesisHash: String? = nil,
        eraOperationFactory: ExtrinsicEraOperationFactoryProtocol = MortalEraOperationFactory()
    ) {
        self.accountId = accountId
        self.chainFormat = chainFormat
        self.cryptoType = cryptoType
        self.runtimeRegistry = runtimeRegistry
        self.engine = engine
        self.expectedGenesisHash = expectedGenesisHash
        self.pinnedGenesisHash = pinnedGenesisHash
        self.eraOperationFactory = eraOperationFactory
    }

    /// Set when the runtime is an Asset Hub staking runtime. Its extrinsics are signed against the genesis hash compiled
    /// into the route, never a node's answer, with every signed extension checked against the runtime's metadata.
    private var assetHubStakingRoute: AssetHubStakingRoute? {
        (runtimeRegistry as? StakingRuntimeIdentifying).flatMap { AssetHubStakingRoute.staking(on: $0.chainId) }
    }

    /// The account and chain a submission is recorded for: the chain whose genesis hash the extrinsic is signed against.
    /// Nil when no caller named one, because the node's own answer is no identity to hold an account by.
    var pendingSendScope: SubstratePendingSendScope? {
        (pinnedGenesisHash ?? assetHubStakingRoute?.stakingChainId ?? expectedGenesisHash).flatMap {
            SubstratePendingSendScope(chainId: $0, sender: accountId)
        }
    }

    private func createNonceOperation() -> BaseOperation<UInt32> {
        do {
            let address = try accountId.toAddress(using: chainFormat)
            return JSONRPCListOperation<UInt32>(
                engine: engine,
                method: RPCMethod.getExtrinsicNonce,
                parameters: [address]
            )
        } catch {
            return BaseOperation.createWithError(error)
        }
    }

    private func createBlockHashOperation(
        connection: JSONRPCEngine,
        for numberClosure: @escaping () throws -> BlockNumber
    ) -> BaseOperation<String> {
        let requestOperation = JSONRPCListOperation<String>(
            engine: connection,
            method: RPCMethod.getBlockHash
        )

        requestOperation.configurationBlock = {
            do {
                let blockNumber = try numberClosure()
                requestOperation.parameters = [blockNumber.toHex()]
            } catch {
                requestOperation.result = .failure(error)
            }
        }

        return requestOperation
    }

    // swiftlint:disable function_body_length
    /// - Parameter requireMortalEra: refuse with `ExtrinsicSubmissionTrackingError.mortalEraUnavailable`, before
    ///   anything is signed, when the era would be immortal.
    private func createExtrinsicOperations(
        customClosure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int,
        requireMortalEra: Bool,
        signingClosure: @escaping (Data) throws -> Data
    ) -> BuiltExtrinsicOperations {
        let currentCryptoType = cryptoType
        let currentAccountId = accountId
        let currentChainFormat = chainFormat
        let assetHubRoute = assetHubStakingRoute

        let nonceOperation = createNonceOperation()
        let codingFactoryOperation = runtimeRegistry.fetchCoderFactoryOperation()

        let genesisBlockOperation = createGenesisBlockHashOperation()

        let eraWrapper = eraOperationFactory.createOperation(
            from: engine,
            runtimeService: runtimeRegistry
        )

        let eraBlockOperation = createBlockHashOperation(
            connection: engine
        ) {
            try eraWrapper.targetOperation.extractNoCancellableResultData().blockNumber
        }

        eraBlockOperation.addDependency(eraWrapper.targetOperation)

        let extrinsicsOperation = ClosureOperation<[Data]> {
            // A node that serves another network fails here, before anything is built or signed.
            let genesisHash = try genesisBlockOperation.extractNoCancellableResultData()
            let nonce = try nonceOperation.extractNoCancellableResultData()
            let codingFactory = try codingFactoryOperation.extractNoCancellableResultData()
            let era = try eraWrapper.targetOperation.extractNoCancellableResultData().extrinsicEra
            if requireMortalEra, case .immortal = era {
                throw ExtrinsicSubmissionTrackingError.mortalEraUnavailable
            }
            let eraBlockHash = try eraBlockOperation.extractNoCancellableResultData()

            let account: MultiAddress = codingFactory.metadata.multiAddressParameter(
                accountId: currentAccountId,
                chainFormat: currentChainFormat.asSfCrypto()
            )
            if let route = assetHubRoute,
               genesisHash.replacingOccurrences(of: "0x", with: "") != route.stakingChainId {
                throw ChainRegistryError.chainUnavailable(chainId: route.stakingChainId)
            }

            let extrinsics: [Data] = try (0 ..< numberOfExtrinsics).map { index in
                let initial: ExtrinsicBuilderProtocol
                if let route = assetHubRoute {
                    initial = try AssetHubExtrinsicBuilder(factory: codingFactory, genesisHash: route.stakingChainId)
                } else {
                    initial = ExtrinsicBuilder(
                        specVersion: codingFactory.specVersion,
                        transactionVersion: codingFactory.txVersion,
                        genesisHash: genesisHash
                    )
                }

                var builder = try initial
                    .with(address: account)
                    .with(era: era, blockHash: eraBlockHash)
                    .with(nonce: nonce + UInt32(index))

                builder = try customClosure(builder, index).signing(
                    by: signingClosure,
                    of: currentCryptoType,
                    using: codingFactory.createEncoder(),
                    metadata: codingFactory.metadata
                )

                return try builder.build(
                    encodingBy: codingFactory.createEncoder(),
                    metadata: codingFactory.metadata
                )
            }

            return extrinsics
        }

        let dependencies = [nonceOperation, codingFactoryOperation, genesisBlockOperation] +
            eraWrapper.allOperations + [eraBlockOperation]

        dependencies.forEach { extrinsicsOperation.addDependency($0) }

        return BuiltExtrinsicOperations(
            wrapper: CompoundOperationWrapper(targetOperation: extrinsicsOperation, dependencies: dependencies),
            nonce: nonceOperation,
            era: eraWrapper.targetOperation
        )
    }

    /// Builds and signs one extrinsic, hands its draft to `beforeSubmission` and gives it to the node only if that
    /// returns. For `ExtrinsicService` alone: `beforeSubmission` must record the draft with the pending-send gate.
    func submissionOperation(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: SigningWrapperProtocol,
        method: ExtrinsicSubmissionMethod,
        beforeSubmission: @escaping ExtrinsicBeforeSubmissionClosure
    ) -> CompoundOperationWrapper<SubmittedExtrinsic> {
        // It must expire: only then can a submission whose outcome is unknown be settled.
        let built = createExtrinsicOperations(
            customClosure: { builder, _ in try closure(builder) },
            numberOfExtrinsics: 1,
            requireMortalEra: true,
            signingClosure: { data in try signer.sign(data).rawData() }
        )

        // A failure here sends nothing.
        let draftOperation = ClosureOperation<Data> {
            guard let extrinsic = try built.wrapper.targetOperation.extractNoCancellableResultData().first else {
                throw BaseOperationError.unexpectedDependentResult
            }
            let nonce = try built.nonce.extractNoCancellableResultData()
            let era = try built.era.extractNoCancellableResultData()
            let draft = try ExtrinsicSubmissionDraft(
                extrinsic: extrinsic,
                nonce: nonce,
                era: era.extrinsicEra,
                eraBlock: UInt64(era.blockNumber)
            )
            // The confirmed intent is checked first: an extrinsic it does not name is not even recorded.
            try signer.mutationAuthorization?.bindSubmission(extrinsic: extrinsic, method: method.name)
            try beforeSubmission(draft)
            return extrinsic
        }
        draftOperation.addDependency(built.wrapper.targetOperation)

        let submitOperation = JSONRPCListOperation<String>(
            engine: engine,
            method: method.name,
            parameters: nil,
            timeout: method.timeout,
            // One copy only: when the socket drops, the answer to a second one says nothing about the first.
            requestOptions: signer.mutationAuthorization.map { JSONRPCOptions(writeAuthorization: $0) }
                ?? JSONRPCOptions(resendOnReconnect: false)
        )
        submitOperation.configurationBlock = {
            do {
                let extrinsic = try draftOperation.extractNoCancellableResultData()
                submitOperation.parameters = [extrinsic.toHex(includePrefix: true)]
            } catch {
                submitOperation.result = .failure(error)
            }
        }
        submitOperation.addDependency(draftOperation)

        let submittedOperation = ClosureOperation<SubmittedExtrinsic> {
            let reply = try submitOperation.extractNoCancellableResultData()
            guard let extrinsic = submitOperation.parameters?.first else {
                throw BaseOperationError.unexpectedDependentResult
            }
            return SubmittedExtrinsic(reply: reply, extrinsic: extrinsic)
        }
        submittedOperation.addDependency(submitOperation)

        return CompoundOperationWrapper(
            targetOperation: submittedOperation,
            dependencies: built.wrapper.allOperations + [draftOperation, submitOperation]
        )
    }
    // swiftlint:enable function_body_length
}

/// The extrinsics, and the nonce and era operations they were built from.
private struct BuiltExtrinsicOperations {
    let wrapper: CompoundOperationWrapper<[Data]>
    let nonce: BaseOperation<UInt32>
    let era: BaseOperation<ExtrinsicEraParameters>
}

extension ExtrinsicOperationFactory: ExtrinsicOperationFactoryProtocol {
    func estimateFeeOperation(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int
    )
        -> CompoundOperationWrapper<[FeeExtrinsicResult]> {
        let currentCryptoType = cryptoType

        let signingClosure: (Data) throws -> Data = { data in
            try DummySigner(cryptoType: currentCryptoType).sign(data).rawData()
        }

        let builderWrapper = createExtrinsicOperations(
            customClosure: closure,
            numberOfExtrinsics: numberOfExtrinsics,
            requireMortalEra: false,
            signingClosure: signingClosure
        ).wrapper

        let feeOperationList: [JSONRPCListOperation<RuntimeDispatchInfo>] =
            (0 ..< numberOfExtrinsics).map { index in
                let infoOperation = JSONRPCListOperation<RuntimeDispatchInfo>(
                    engine: engine,
                    method: RPCMethod.paymentInfo
                )

                infoOperation.configurationBlock = {
                    do {
                        let extrinsics = try builderWrapper.targetOperation.extractNoCancellableResultData()
                        let extrinsic = extrinsics[index].toHex(includePrefix: true)
                        infoOperation.parameters = [extrinsic]
                    } catch {
                        infoOperation.result = .failure(error)
                    }
                }

                infoOperation.addDependency(builderWrapper.targetOperation)

                return infoOperation
            }

        let wrapperOperation = ClosureOperation<[FeeExtrinsicResult]> {
            feeOperationList.map { feeOperation in
                if let result = feeOperation.result {
                    return result
                } else {
                    return .failure(BaseOperationError.parentOperationCancelled)
                }
            }
        }

        feeOperationList.forEach { feeOperation in
            wrapperOperation.addDependency(feeOperation)
        }

        return CompoundOperationWrapper(
            targetOperation: wrapperOperation,
            dependencies: builderWrapper.allOperations + feeOperationList
        )
    }

    func createGenesisBlockHashOperation() -> BaseOperation<String> {
        if let genesisHash = pinnedGenesisHash ?? assetHubStakingRoute?.stakingChainId {
            return ClosureOperation { genesisHash }
        }

        if let expectedGenesisHash {
            return VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: expectedGenesisHash)
        }

        return createBlockHashOperation(
            connection: engine,
            for: { 0 }
        )
    }
}
