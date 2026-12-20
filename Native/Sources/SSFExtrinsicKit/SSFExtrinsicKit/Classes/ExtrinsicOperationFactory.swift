import Foundation
import IrohaCrypto
import RobinHood
import SSFCrypto
import SSFEraKit
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils

public typealias ExtrinsicBuilderClosure = (ExtrinsicBuilderProtocol) throws
    -> (ExtrinsicBuilderProtocol)
public typealias ExtrinsicBuilderIndexedClosure = (ExtrinsicBuilderProtocol, Int) throws
    -> (ExtrinsicBuilderProtocol)

public protocol ExtrinsicOperationFactoryProtocol {
    func estimateFeeOperation(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int
    )
        -> CompoundOperationWrapper<[FeeExtrinsicResult]>

    func submit(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        signer: TransactionSignerProtocol,
        numberOfExtrinsics: Int
    ) -> CompoundOperationWrapper<[SubmitExtrinsicResult]>

    func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol
    ) -> CompoundOperationWrapper<SubmitAndWatchExtrinsicResult>

    func createGenesisBlockHashOperation() -> BaseOperation<String>

    /// Builds and signs one extrinsic, hands its draft to `beforeSubmission` and submits it only if that returns.
    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        beforeSubmission: @escaping ExtrinsicBeforeSubmissionClosure
    ) -> CompoundOperationWrapper<String>

    func finalizedHeadOperation() -> CompoundOperationWrapper<ExtrinsicFinalizedHead>

    func senderNonceOperation(atBlockHash blockHash: String) -> CompoundOperationWrapper<UInt32>
}

extension ExtrinsicOperationFactoryProtocol {
    func estimateFeeOperation(_ closure: @escaping ExtrinsicBuilderClosure)
        -> CompoundOperationWrapper<RuntimeDispatchInfo>
    {
        let wrapperClosure: ExtrinsicBuilderIndexedClosure = { builder, _ in
            try closure(builder)
        }

        let feeOperation = estimateFeeOperation(
            wrapperClosure,
            numberOfExtrinsics: 1
        )

        let resultMappingOperation = ClosureOperation<RuntimeDispatchInfo> {
            guard let result = try feeOperation.targetOperation.extractNoCancellableResultData()
                .first else
            {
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

    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol
    ) -> CompoundOperationWrapper<String> {
        let wrapperClosure: ExtrinsicBuilderIndexedClosure = { builder, _ in
            try closure(builder)
        }

        let submitOperation = submit(
            wrapperClosure,
            signer: signer,
            numberOfExtrinsics: 1
        )

        let resultMappingOperation = ClosureOperation<String> {
            guard let result = try submitOperation.targetOperation.extractNoCancellableResultData()
                .first else
            {
                throw BaseOperationError.unexpectedDependentResult
            }

            return try result.get()
        }

        resultMappingOperation.addDependency(submitOperation.targetOperation)

        return CompoundOperationWrapper(
            targetOperation: resultMappingOperation,
            dependencies: submitOperation.allOperations
        )
    }
}

final class ExtrinsicOperationFactory {
    let accountId: AccountId
    let cryptoType: CryptoType
    let chainFormat: SFChainFormat
    let runtimeRegistry: RuntimeCodingServiceProtocol
    let engine: JSONRPCEngine
    /// Genesis hash of the chain the wallet means to sign for (the catalog chain id). The node
    /// that answers the connection is only compared with it, it never supplies it.
    let expectedGenesisHash: String
    let eraOperationFactory: ExtrinsicEraOperationFactoryProtocol

    init(
        accountId: AccountId,
        chainFormat: SFChainFormat,
        cryptoType: CryptoType,
        runtimeRegistry: RuntimeCodingServiceProtocol,
        engine: JSONRPCEngine,
        expectedGenesisHash: String,
        eraOperationFactory: ExtrinsicEraOperationFactoryProtocol = MortalEraOperationFactory()
    ) {
        self.accountId = accountId
        self.chainFormat = chainFormat
        self.cryptoType = cryptoType
        self.runtimeRegistry = runtimeRegistry
        self.engine = engine
        self.expectedGenesisHash = expectedGenesisHash
        self.eraOperationFactory = eraOperationFactory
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

    private func createExtrinsicOperation(
        customClosure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int,
        signingClosure: @escaping (Data) throws -> Data
    ) -> CompoundOperationWrapper<[Data]> {
        createExtrinsicOperations(
            customClosure: customClosure,
            numberOfExtrinsics: numberOfExtrinsics,
            requireMortalEra: false,
            signingClosure: signingClosure
        ).wrapper
    }

    /// - Parameter requireMortalEra: refuse with `ExtrinsicSubmissionTrackingError.mortalEraUnavailable`, before
    ///   anything is signed, when the era would be immortal.
    // swiftlint:disable:next function_body_length
    private func createExtrinsicOperations(
        customClosure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int,
        requireMortalEra: Bool,
        signingClosure: @escaping (Data) throws -> Data
    ) -> BuiltExtrinsicOperations {
        let currentCryptoType = cryptoType
        let currentAccountId = accountId
        let currentChainFormat = chainFormat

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
                chainFormat: currentChainFormat
            )

            let extrinsics: [Data] = try (0 ..< numberOfExtrinsics).map { index in
                var builder: ExtrinsicBuilderProtocol =
                    try ExtrinsicBuilder(
                        specVersion: codingFactory.specVersion,
                        transactionVersion: codingFactory.txVersion,
                        genesisHash: genesisHash /* ,
                         runtimeMetadataProvider: runtimeRegistry */
                    )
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

        let wrapper = CompoundOperationWrapper(
            targetOperation: extrinsicsOperation,
            dependencies: dependencies
        )
        return BuiltExtrinsicOperations(wrapper: wrapper, nonce: nonceOperation, era: eraWrapper.targetOperation)
    }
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
        -> CompoundOperationWrapper<[FeeExtrinsicResult]>
    {
        let currentCryptoType = cryptoType

        let signingClosure: (Data) throws -> Data = { data in
            try DummySigner(cryptoType: currentCryptoType).sign(data).rawData()
        }

        let builderWrapper = createExtrinsicOperation(
            customClosure: closure,
            numberOfExtrinsics: numberOfExtrinsics,
            signingClosure: signingClosure
        )

        let feeOperationList: [JSONRPCListOperation<RuntimeDispatchInfo>] =
            (0 ..< numberOfExtrinsics).map { index in
                let infoOperation = JSONRPCListOperation<RuntimeDispatchInfo>(
                    engine: engine,
                    method: RPCMethod.paymentInfo
                )

                infoOperation.configurationBlock = {
                    do {
                        let extrinsics = try builderWrapper.targetOperation
                            .extractNoCancellableResultData()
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

        for feeOperation in feeOperationList {
            wrapperOperation.addDependency(feeOperation)
        }

        return CompoundOperationWrapper(
            targetOperation: wrapperOperation,
            dependencies: builderWrapper.allOperations + feeOperationList
        )
    }

    func submitAndWatch(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol
    ) -> CompoundOperationWrapper<SubmitAndWatchExtrinsicResult> {
        let wrapperClosure: ExtrinsicBuilderIndexedClosure = { builder, _ in
            try closure(builder)
        }

        let signingClosure: (Data) throws -> Data = { data in
            try signer.sign(data).rawData()
        }

        let builderWrapper = createExtrinsicOperation(
            customClosure: wrapperClosure,
            numberOfExtrinsics: 1,
            signingClosure: signingClosure
        )

        let submitOperation = JSONRPCListOperation<String>(
            engine: engine,
            method: "author_submitAndWatchExtrinsic",
            parameters: nil,
            timeout: 60
        )
        submitOperation.configurationBlock = {
            do {
                guard let extrinsic = try builderWrapper
                    .targetOperation
                    .extractNoCancellableResultData()
                    .first?
                    .toHex(includePrefix: true) else
                {
                    throw BaseOperationError.unexpectedDependentResult
                }

                submitOperation.parameters = [extrinsic]
            } catch {
                submitOperation.result = .failure(error)
            }
        }

        submitOperation.addDependency(builderWrapper.targetOperation)

        let wrapperOperation = ClosureOperation<SubmitAndWatchExtrinsicResult> {
            if let result = submitOperation.result {
                return (result, submitOperation.parameters?.first)
            } else {
                throw BaseOperationError.unexpectedDependentResult
            }
        }

        wrapperOperation.addDependency(submitOperation)

        return CompoundOperationWrapper(
            targetOperation: wrapperOperation,
            dependencies: builderWrapper.allOperations + [submitOperation]
        )
    }

    func submit(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        signer: TransactionSignerProtocol,
        numberOfExtrinsics: Int
    ) -> CompoundOperationWrapper<[SubmitExtrinsicResult]> {
        let signingClosure: (Data) throws -> Data = { data in
            try signer.sign(data).rawData()
        }

        let builderWrapper = createExtrinsicOperation(
            customClosure: closure,
            numberOfExtrinsics: numberOfExtrinsics,
            signingClosure: signingClosure
        )

        let submitOperationList: [JSONRPCListOperation<String>] =
            (0 ..< numberOfExtrinsics).map { index in
                let submitOperation = JSONRPCListOperation<String>(
                    engine: engine,
                    method: RPCMethod.submitExtrinsic
                )

                submitOperation.configurationBlock = {
                    do {
                        let extrinsics = try builderWrapper.targetOperation
                            .extractNoCancellableResultData()
                        let extrinsic = extrinsics[index].toHex(includePrefix: true)

                        submitOperation.parameters = [extrinsic]
                    } catch {
                        submitOperation.result = .failure(error)
                    }
                }

                submitOperation.addDependency(builderWrapper.targetOperation)

                return submitOperation
            }

        let wrapperOperation = ClosureOperation<[SubmitExtrinsicResult]> {
            submitOperationList.map { submitOperation in
                if let result = submitOperation.result {
                    return result
                } else {
                    return .failure(BaseOperationError.parentOperationCancelled)
                }
            }
        }

        for submitOperation in submitOperationList {
            wrapperOperation.addDependency(submitOperation)
        }

        return CompoundOperationWrapper(
            targetOperation: wrapperOperation,
            dependencies: builderWrapper.allOperations + submitOperationList
        )
    }

    func createGenesisBlockHashOperation() -> BaseOperation<String> {
        VerifiedGenesisHashOperation(
            engine: engine,
            expectedGenesisHash: expectedGenesisHash
        )
    }

    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer: TransactionSignerProtocol,
        beforeSubmission: @escaping ExtrinsicBeforeSubmissionClosure
    ) -> CompoundOperationWrapper<String> {
        // A tracked extrinsic must expire: only then can a submission whose outcome is unknown be settled.
        let built = createExtrinsicOperations(
            customClosure: { builder, _ in try closure(builder) },
            numberOfExtrinsics: 1,
            requireMortalEra: true,
            signingClosure: { data in try signer.sign(data).rawData() }
        )

        // The draft is handed over before the extrinsic can leave the app; a failure here sends nothing.
        let draftOperation = ClosureOperation<Data> {
            guard let extrinsic = try built.wrapper.targetOperation.extractNoCancellableResultData().first else {
                throw BaseOperationError.unexpectedDependentResult
            }
            let nonce = try built.nonce.extractNoCancellableResultData()
            let era = try built.era.extractNoCancellableResultData()
            let mortalityEnd: UInt64
            switch era.extrinsicEra {
            case .immortal:
                throw ExtrinsicSubmissionTrackingError.mortalEraUnavailable
            case let .mortal(period, _):
                mortalityEnd = UInt64(era.blockNumber) + period
            }
            let hash = try extrinsic.blake2b32().toHex(includePrefix: true)
            try beforeSubmission(ExtrinsicSubmissionDraft(
                extrinsicHash: hash,
                nonce: nonce,
                mortalityEndBlock: mortalityEnd
            ))
            return extrinsic
        }
        draftOperation.addDependency(built.wrapper.targetOperation)

        let submitOperation = JSONRPCListOperation<String>(engine: engine, method: RPCMethod.submitExtrinsic)
        submitOperation.configurationBlock = {
            do {
                let extrinsic = try draftOperation.extractNoCancellableResultData()
                submitOperation.parameters = [extrinsic.toHex(includePrefix: true)]
            } catch {
                submitOperation.result = .failure(error)
            }
        }
        submitOperation.addDependency(draftOperation)

        return CompoundOperationWrapper(
            targetOperation: submitOperation,
            dependencies: built.wrapper.allOperations + [draftOperation]
        )
    }

    func finalizedHeadOperation() -> CompoundOperationWrapper<ExtrinsicFinalizedHead> {
        let hashOperation = JSONRPCListOperation<String>(engine: engine, method: RPCMethod.getFinalizedBlockHash)
        let headerOperation = JSONRPCListOperation<Block.Header>(engine: engine, method: RPCMethod.getBlockHeader)
        headerOperation.configurationBlock = {
            do {
                let hash = try hashOperation.extractNoCancellableResultData()
                headerOperation.parameters = [hash]
            } catch {
                headerOperation.result = .failure(error)
            }
        }
        headerOperation.addDependency(hashOperation)

        let headOperation = ClosureOperation<ExtrinsicFinalizedHead> {
            let hash = try hashOperation.extractNoCancellableResultData()
            let number = try headerOperation.extractNoCancellableResultData().number
            let digits = number.hasPrefix("0x") ? String(number.dropFirst(2)) : number
            guard !digits.isEmpty, let value = UInt64(digits, radix: 16) else {
                throw ExtrinsicSubmissionTrackingError.unreadableHeader
            }
            return ExtrinsicFinalizedHead(blockHash: hash, number: value)
        }
        headOperation.addDependency(headerOperation)

        return CompoundOperationWrapper(
            targetOperation: headOperation,
            dependencies: [hashOperation, headerOperation]
        )
    }

    /// `AccountNonceApi_account_nonce` in the state of `blockHash`. `system_accountNextIndex` would also count the
    /// sender's extrinsics in the pool, and an extrinsic only in the pool can still expire without being included.
    func senderNonceOperation(atBlockHash blockHash: String) -> CompoundOperationWrapper<UInt32> {
        let callOperation = JSONRPCListOperation<String>(
            engine: engine,
            method: RPCMethod.stateCall,
            parameters: ["AccountNonceApi_account_nonce", accountId.toHex(includePrefix: true), blockHash]
        )
        let nonceOperation = ClosureOperation<UInt32> {
            let bytes = try Data(hexStringSSF: callOperation.extractNoCancellableResultData())
            guard let nonce = Self.decodeNonce(bytes) else {
                throw ExtrinsicSubmissionTrackingError.unreadableNonce
            }
            return nonce
        }
        nonceOperation.addDependency(callOperation)

        return CompoundOperationWrapper(targetOperation: nonceOperation, dependencies: [callOperation])
    }

    /// A SCALE u32, or a u64 that fits one: the runtime's account index type.
    static func decodeNonce(_ bytes: Data) -> UInt32? {
        guard bytes.count == 4 || bytes.count == 8 else {
            return nil
        }
        let value = bytes.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return UInt32(exactly: value)
    }
}
