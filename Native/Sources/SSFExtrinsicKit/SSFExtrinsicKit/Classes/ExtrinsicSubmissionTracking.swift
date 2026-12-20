import Foundation
import SSFModels
import SSFSigner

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
}

/// Called with the signed extrinsic's draft before it is submitted. When it throws, nothing is submitted and the
/// submission fails with its error.
public typealias ExtrinsicBeforeSubmissionClosure = (ExtrinsicSubmissionDraft) throws -> Void

public enum ExtrinsicSubmissionTrackingError: Error, Equatable {
    /// The service cannot track a submission; nothing was sent.
    case unsupported
    /// The node returned a block header without a readable number.
    case unreadableHeader
    /// A tracked extrinsic would have had an immortal era, so it could never expire and its sender could never send
    /// again until it was included; nothing was signed or sent.
    case mortalEraUnavailable
}

/// A service that does not track submissions refuses tracked ones: nothing is sent and nothing is read.
public extension ExtrinsicServiceProtocol {
    var senderAccountId: AccountId? {
        nil
    }

    func fetchFinalizedHeadNumber(
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping (Result<UInt64, Error>) -> Void
    ) {
        queue.async { completionClosure(.failure(ExtrinsicSubmissionTrackingError.unsupported)) }
    }

    func fetchSenderNextNonce(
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
