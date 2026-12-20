import Foundation
import IrohaCrypto
import RobinHood
import SSFEraKit
import SSFExtrinsicKit
import SSFModels
import SSFSigner
import SSFUtils
import XCTest
@testable import fearless

/// The extrinsic service hands the signed extrinsic's hash, nonce and mortality to the sender before the extrinsic
/// leaves the app, and sends nothing when the sender cannot record them.
final class SubstrateExtrinsicTrackingTests: XCTestCase {
    private let genesis = String(repeating: "ab", count: 32)
    private let eraBlockHash = "0x" + String(repeating: "cd", count: 32)

    func testTheDraftIsHandedOverBeforeTheExtrinsicIsSubmittedAndNamesIt() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 7, finalizedNumber: 100)
        let service = try makeService(node: node)
        var drafts: [SSFExtrinsicKit.ExtrinsicSubmissionDraft] = []
        var submissionsSeenByTheDraft: [Int] = []

        let result = submit(service) { draft in
            drafts.append(draft)
            submissionsSeenByTheDraft.append(node.submitted.count)
        }

        if case let .failure(error) = result, drafts.isEmpty {
            XCTFail("Failed before the draft: \(error); the node was asked \(node.engine.methods)")
        }
        let draft = try XCTUnwrap(drafts.first)
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(submissionsSeenByTheDraft, [0], "The draft comes before the submission")
        let extrinsic = try XCTUnwrap(node.submitted.first)
        XCTAssertEqual(node.submitted.count, 1)
        XCTAssertEqual(draft.extrinsicHash, try Data(hexStringSSF: extrinsic).blake2b32().toHex(includePrefix: true))
        XCTAssertEqual(try result.get(), draft.extrinsicHash)
        XCTAssertEqual(draft.nonce, 7)

        // The era is born at the finalized block it was asked for; it ends one period later.
        XCTAssertTrue(node.blockHashRequests.contains(100))
        let end = try XCTUnwrap(draft.mortalityEndBlock)
        let period = end - 100
        XCTAssertGreaterThanOrEqual(period, 4)
        XCTAssertLessThanOrEqual(period, 1 << 16)
        XCTAssertEqual(period & (period - 1), 0, "The period is a power of two")
    }

    func testNothingIsSubmittedWhenTheDraftCannotBeRecorded() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 7, finalizedNumber: 100)
        let service = try makeService(node: node)

        let result = submit(service) { _ in throw PendingSendError.recordUnavailable }

        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(
                error as? PendingSendError,
                .recordUnavailable,
                "\(error); the node was asked \(node.engine.methods)"
            )
        }
        XCTAssertTrue(node.submitted.isEmpty)
    }

    /// An immortal extrinsic never expires, so one whose outcome is unknown would hold its sender until the nonce
    /// moved. A tracked submission refuses it before anything is signed.
    func testAnImmortalEraIsRefusedBeforeSigningAndNothingIsHandedOverOrSubmitted() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 7, finalizedNumber: 100)
        let signer = TrackingSigner()
        let service = try makeService(node: node, era: SSFEraKit.ImmortalEraOperationFactory())
        var drafts: [SSFExtrinsicKit.ExtrinsicSubmissionDraft] = []

        let result = submit(service, signer: signer) { drafts.append($0) }

        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(
                error as? ExtrinsicSubmissionTrackingError,
                .mortalEraUnavailable,
                "\(error); the node was asked \(node.engine.methods)"
            )
        }
        XCTAssertEqual(signer.signCount, 0, "Nothing was signed")
        XCTAssertTrue(drafts.isEmpty, "No draft was handed over")
        XCTAssertTrue(node.submitted.isEmpty, "Nothing was submitted")
    }

    /// The nonce is read in the finalized block's state, not from `system_accountNextIndex`, which counts the pool.
    func testTheFinalizedHeadAndTheSenderNonceInItsStateAreRead() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 41, finalizedNumber: 0x1234)
        node.finalizedNonce = "0x28000000"
        let service = try makeService(node: node)

        let head = try wait { service.fetchFinalizedHead(runningIn: .global(), completion: $0) }.get()
        XCTAssertEqual(head, ExtrinsicFinalizedHead(blockHash: TrackingNode.finalizedHash, number: 0x1234))
        let nonce = wait { service.fetchSenderNonce(atBlockHash: head.blockHash, runningIn: .global(), completion: $0) }

        XCTAssertEqual(try nonce.get(), 40, "The pool's 41 is not counted")
        XCTAssertEqual(node.stateCalls, [[
            "AccountNonceApi_account_nonce", TrackingNode.sender.toHex(includePrefix: true), TrackingNode.finalizedHash
        ]])
        XCTAssertFalse(node.engine.methods.contains(RPCMethod.getExtrinsicNonce))
        XCTAssertEqual(service.senderAccountId, TrackingNode.sender)
    }

    func testANonceOfAnotherWidthIsAnErrorAndAU64IsRead() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 1, finalizedNumber: 1)
        let service = try makeService(node: node)
        let read = {
            self.wait {
                service.fetchSenderNonce(atBlockHash: TrackingNode.finalizedHash, runningIn: .global(), completion: $0)
            }
        }

        node.finalizedNonce = "0x0c00"
        XCTAssertThrowsError(try read().get()) { error in
            XCTAssertEqual(error as? ExtrinsicSubmissionTrackingError, .unreadableNonce)
        }
        node.finalizedNonce = "0x0100000001000000"
        XCTAssertThrowsError(try read().get(), "Beyond u32")
        node.finalizedNonce = "0x0c00000000000000"
        XCTAssertEqual(try read().get(), 12)
    }

    func testAnUnreadableHeadIsAnError() throws {
        let node = TrackingNode(genesis: genesis, eraBlockHash: eraBlockHash, nonce: 1, finalizedNumber: 1)
        node.headerNumber = "0x"
        let service = try makeService(node: node)

        XCTAssertThrowsError(try wait { service.fetchFinalizedHead(runningIn: .global(), completion: $0) }.get())
    }

    // MARK: - Helpers

    private func makeService(
        node: TrackingNode,
        era: SSFEraKit.ExtrinsicEraOperationFactoryProtocol = SSFEraKit.MortalEraOperationFactory()
    ) throws -> SSFExtrinsicKit.ExtrinsicServiceProtocol {
        try SSFExtrinsicKit.ExtrinsicService(
            accountId: TrackingNode.sender,
            chainFormat: .sfSubstrate(42),
            cryptoType: .sr25519,
            runtimeRegistry: Self.makeRegistry(),
            engine: node.engine,
            expectedGenesisHash: genesis,
            operationManager: OperationManager(),
            eraOperationFactory: era
        )
    }

    /// Westend metadata v14 names the signer's Address type in the extrinsic parameters;
    /// the older fixture cannot, and signing fails before any draft exists.
    private static func makeRegistry() throws -> RuntimeCodingServiceStub {
        try RuntimeCodingServiceStub(factory: RuntimeCodingServiceStub.createWestendCodingFactory(metadataVersion: 14))
    }

    private func submit(
        _ service: SSFExtrinsicKit.ExtrinsicServiceProtocol,
        signer: TrackingSigner = TrackingSigner(),
        beforeSubmission: @escaping (SSFExtrinsicKit.ExtrinsicSubmissionDraft) throws -> Void
    ) -> Result<String, Error> {
        var argument = "remark"
        if let factory = try? Self.makeRegistry().factory,
           let function = try? factory.metadata.getFunction(from: "System", with: "remark"),
           let name = function.arguments.first?.name {
            argument = name
        }
        let call = RuntimeCall(
            moduleName: "System",
            callName: "remark",
            args: JSON.dictionaryValue([argument: .arrayValue([])])
        )
        return wait { completion in
            service.submit(
                { try $0.adding(call: call) },
                signer: signer,
                runningIn: .global(),
                beforeSubmission: beforeSubmission,
                completion: completion
            )
        }
    }

    private func wait<T>(_ start: (@escaping (Result<T, Error>) -> Void) -> Void) -> Result<T, Error> {
        let finished = expectation(description: "finished")
        var outcome: Result<T, Error> = .failure(TrackingNode.Unanswered())
        start { result in
            outcome = result
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        return outcome
    }
}

/// A node of a chain whose genesis, era block, nonce and finalized head are fixed. It answers a submission with the
/// extrinsic's hash and remembers what was submitted.
private final class TrackingNode {
    struct Unanswered: Error {}

    static let sender = Data(repeating: 0x2A, count: 32)
    static let finalizedHash = "0x" + String(repeating: "fa", count: 32)

    let engine: CovFRtMethodEngine
    var headerNumber: String
    /// `AccountNonceApi_account_nonce` in the finalized block, SCALE-encoded.
    var finalizedNonce = "0x07000000"
    private let lock = NSLock()
    private var submittedStore: [String] = []
    private var blockHashStore: [UInt64] = []
    private var stateCallStore: [[String]] = []

    var stateCalls: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return stateCallStore
    }

    var submitted: [String] {
        lock.lock()
        defer { lock.unlock() }
        return submittedStore
    }

    var blockHashRequests: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return blockHashStore
    }

    init(genesis: String, eraBlockHash: String, nonce: UInt32, finalizedNumber: UInt64) {
        headerNumber = "0x" + String(finalizedNumber, radix: 16)
        var node: TrackingNode?
        engine = CovFRtMethodEngine { method, params in
            guard let node else { throw Unanswered() }
            switch method {
            case RPCMethod.getBlockHash:
                let number = params.first.flatMap { UInt64($0.dropFirst(2), radix: 16) } ?? 0
                node.record(blockHash: number)
                return number == 0 ? "0x" + genesis : eraBlockHash
            case RPCMethod.getExtrinsicNonce:
                return nonce
            case RPCMethod.getFinalizedBlockHash:
                return TrackingNode.finalizedHash
            case RPCMethod.stateCall:
                node.record(stateCall: params)
                guard params.first == "AccountNonceApi_account_nonce" else { throw Unanswered() }
                return node.finalizedNonce
            case RPCMethod.getBlockHeader:
                return covFRtHeader(number: node.headerNumber, parent: "")
            case RPCMethod.submitExtrinsic:
                let extrinsic = try params.first ?? { throw Unanswered() }()
                node.record(submitted: extrinsic)
                return try Data(hexStringSSF: extrinsic).blake2b32().toHex(includePrefix: true)
            default:
                throw Unanswered()
            }
        }
        node = self
    }

    private func record(submitted extrinsic: String) {
        lock.lock()
        submittedStore.append(extrinsic)
        lock.unlock()
    }

    private func record(stateCall params: [String]) {
        lock.lock()
        stateCallStore.append(params)
        lock.unlock()
    }

    private func record(blockHash number: UInt64) {
        lock.lock()
        blockHashStore.append(number)
        lock.unlock()
    }
}

/// Signs with a fixed signature, like the fee estimate's signer, and counts what it signed.
private final class TrackingSigner: TransactionSignerProtocol {
    private let lock = NSLock()
    private var signed = 0

    var signCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return signed
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        lock.lock()
        signed += 1
        lock.unlock()
        return try SSFSigner.DummySigner(cryptoType: .sr25519).sign(originalData)
    }
}
