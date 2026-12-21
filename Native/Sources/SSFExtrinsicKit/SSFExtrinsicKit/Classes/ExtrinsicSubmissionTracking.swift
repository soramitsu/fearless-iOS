import Foundation
import RobinHood
import SSFCrypto
import SSFModels
import SSFSigner
import SSFUtils

/// What a sender must record before its extrinsic leaves the app, so that a submission whose outcome it never learns
/// can be resolved later. Public data only.
public struct ExtrinsicSubmissionDraft: Equatable {
    /// 0x-prefixed blake2b-256 of the encoded extrinsic: the hash `author_submitExtrinsic` reports.
    public let extrinsicHash: String
    public let nonce: UInt32
    /// The first block that can no longer include the extrinsic (era birth plus period); nil for an immortal one.
    public let mortalityEndBlock: UInt64?

    public init(extrinsicHash: String, nonce: UInt32, mortalityEndBlock: UInt64?) {
        self.extrinsicHash = extrinsicHash
        self.nonce = nonce
        self.mortalityEndBlock = mortalityEndBlock
    }

    /// The draft of a signed extrinsic whose era was born at `eraBlock`. An immortal one can never be settled by its
    /// expiry, so it has no draft.
    public init(extrinsic: Data, nonce: UInt32, era: Era, eraBlock: UInt64) throws {
        guard case let .mortal(period, _) = era else {
            throw ExtrinsicSubmissionTrackingError.mortalEraUnavailable
        }
        try self.init(
            extrinsicHash: extrinsic.blake2b32().toHex(includePrefix: true),
            nonce: nonce,
            mortalityEndBlock: eraBlock + period
        )
    }
}

/// The chain's finalized head.
public struct ExtrinsicFinalizedHead: Equatable {
    /// 0x-prefixed hash of the block.
    public let blockHash: String
    public let number: UInt64

    public init(blockHash: String, number: UInt64) {
        self.blockHash = blockHash
        self.number = number
    }
}

/// Called with the signed extrinsic's draft before it is submitted. When it throws, nothing is submitted and the
/// submission fails with its error.
public typealias ExtrinsicBeforeSubmissionClosure = (ExtrinsicSubmissionDraft) throws -> Void

public enum ExtrinsicSubmissionTrackingError: Error, Equatable {
    /// The service cannot track a submission; nothing was sent.
    case unsupported
    /// The node returned a block header without a readable number.
    case unreadableHeader
    /// The node returned an account nonce that is not a SCALE u32 or u64 within u32.
    case unreadableNonce
    /// A tracked extrinsic would have had an immortal era, so it could never expire and its sender could never send
    /// again until it was included; nothing was signed or sent.
    case mortalEraUnavailable
}

/// Reads what settles a submission whose outcome its sender never learned: the finalized head, and the sender's nonce
/// in that block's own state.
public struct ExtrinsicSettlementReader {
    private let engine: JSONRPCEngine

    public init(engine: JSONRPCEngine) {
        self.engine = engine
    }

    public func finalizedHeadOperation() -> CompoundOperationWrapper<ExtrinsicFinalizedHead> {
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
    public func nonceOperation(
        of accountId: AccountId,
        atBlockHash blockHash: String
    ) -> CompoundOperationWrapper<UInt32> {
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

/// A service that does not track submissions refuses tracked ones: nothing is sent and nothing is read.
public extension ExtrinsicServiceProtocol {
    var senderAccountId: AccountId? {
        nil
    }

    func fetchFinalizedHead(
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<ExtrinsicFinalizedHead, Error>) -> Void
    ) {
        queue.async { completionClosure(.failure(ExtrinsicSubmissionTrackingError.unsupported)) }
    }

    func fetchSenderNonce(
        atBlockHash _: String,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<UInt32, Error>) -> Void
    ) {
        queue.async { completionClosure(.failure(ExtrinsicSubmissionTrackingError.unsupported)) }
    }

    func submit(
        _: @escaping ExtrinsicBuilderClosure,
        signer _: TransactionSignerProtocol,
        runningIn queue: DispatchQueue,
        beforeSubmission _: @escaping ExtrinsicBeforeSubmissionClosure,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    ) {
        queue.async { completionClosure(.failure(ExtrinsicSubmissionTrackingError.unsupported)) }
    }
}
