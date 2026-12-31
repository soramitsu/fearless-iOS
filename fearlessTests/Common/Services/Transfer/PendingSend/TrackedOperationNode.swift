import Foundation
import IrohaCrypto
import RobinHood
import SSFCrypto
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

/// A node of one chain, for the app's real `ExtrinsicService`.
///
/// It takes every extrinsic it is given, and its next index moves with each one, as a node's does that counts its
/// pool. So an app that loses the answer and signs again gets the next nonce, and both extrinsics execute.
final class TrackedOperationNode: JSONRPCEngine {
    /// What a submission gets back. The extrinsic is taken in every case but `refuse`.
    enum Answer {
        /// The extrinsic's hash, or "watch" as the id of a watched one's subscription.
        case hash
        /// The answer is lost: the app only learns that the request failed.
        case lose
        /// Nothing ever comes back, so the app's own timeout ends the request.
        case silence
        case refuse(SSFUtils.JSONRPCError)
    }

    struct AnswerLost: Error {}
    struct Unexpected: Error { let method: String }

    static let submitAndWatch = "author_submitAndWatchExtrinsic"
    static let firstNonce: UInt32 = 7
    static let firstFinalizedBlock: UInt64 = 100

    /// The chain's genesis hash, which is also its catalog id.
    let chainId: String
    let runtime: RuntimeProviderProtocol

    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }

    private let lock = NSLock()
    private var identifier: UInt16 = 0
    private var storedMethods: [String] = []
    private var storedSubmissions: [String] = []
    private var storedAnswer = Answer.hash
    private var storedFinalizedNonce = TrackedOperationNode.firstNonce
    private var storedFinalizedBlock = TrackedOperationNode.firstFinalizedBlock

    init(chainId: String, runtime: RuntimeProviderProtocol) {
        self.chainId = chainId
        self.runtime = runtime
    }

    var answer: Answer {
        get { locked { storedAnswer } }
        set { locked { storedAnswer = newValue } }
    }

    /// The account's nonce in the finalized head's state.
    var finalizedNonce: UInt32 {
        get { locked { storedFinalizedNonce } }
        set { locked { storedFinalizedNonce = newValue } }
    }

    var finalizedBlock: UInt64 {
        get { locked { storedFinalizedBlock } }
        set { locked { storedFinalizedBlock = newValue } }
    }

    /// The extrinsics the node took: each of them executes.
    var taken: [String] { locked { storedSubmissions } }
    var methods: [String] { locked { storedMethods } }

    /// The hash of the extrinsic taken at `index`.
    func hash(at index: Int) throws -> String {
        let extrinsic = try XCTUnwrap(taken.count > index ? taken[index] : nil, "No extrinsic \(index) was taken")
        return try Data(hexStringSSF: extrinsic).blake2b32().toHex(includePrefix: true)
    }

    /// The service the screens use, on this node. `UserDefaults.standard` holds its journal, as in the app.
    /// - Parameter engine: the connection to this node, when it is not the node itself.
    func makeService(account: AccountId, engine: JSONRPCEngine? = nil) -> ExtrinsicService {
        ExtrinsicService(
            accountId: account,
            chainFormat: .substrate(42),
            cryptoType: .sr25519,
            runtimeRegistry: runtime,
            engine: engine ?? self,
            expectedGenesisHash: chainId,
            operationManager: OperationManager()
        )
    }

    // MARK: JSONRPCEngine

    func callMethod<P: Codable, T: Decodable>(
        _ method: String,
        params: P?,
        options _: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        let identifier = generateRequestId()
        do {
            guard let value = try reply(to: method, parameters: strings(params)) else {
                return identifier
            }
            let data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
            closure?(.success(try JSONDecoder().decode(T.self, from: data)))
        } catch {
            closure?(.failure(error))
        }
        return identifier
    }

    func subscribe<P: Codable, T: Decodable>(
        _ method: String,
        params _: P?,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        throw Unexpected(method: method)
    }

    func generateRequestId() -> UInt16 {
        locked {
            identifier &+= 1
            return identifier
        }
    }

    func cancelForIdentifier(_: UInt16) {}
    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url _: URL) {}
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}

    /// What the node answers. Nil when nothing is answered.
    func reply(to method: String, parameters: [String]) throws -> Any? {
        locked { storedMethods.append(method) }
        switch method {
        case RPCMethod.getBlockHash:
            let isGenesis = parameters.first.flatMap { UInt64($0.dropFirst(2), radix: 16) } == 0
            return "0x" + (isGenesis ? chainId : String(repeating: "cd", count: 32))
        case RPCMethod.getExtrinsicNonce:
            return locked { Self.firstNonce + UInt32(storedSubmissions.count) }
        case RPCMethod.getFinalizedBlockHash:
            return "0x" + String(repeating: "fa", count: 32)
        case RPCMethod.getBlockHeader:
            return covFRtHeader(number: "0x" + String(finalizedBlock, radix: 16), parent: "")
        case RPCMethod.stateCall:
            guard parameters.first == "AccountNonceApi_account_nonce" else {
                throw Unexpected(method: method)
            }
            return withUnsafeBytes(of: finalizedNonce.littleEndian) { Data($0) }.toHex(includePrefix: true)
        case RPCMethod.submitExtrinsic, Self.submitAndWatch:
            return try take(parameters, watched: method == Self.submitAndWatch)
        default:
            throw Unexpected(method: method)
        }
    }

    // MARK: Private

    private func take(_ parameters: [String], watched: Bool) throws -> Any? {
        let answer = answer
        if case let .refuse(error) = answer {
            throw error
        }
        guard let extrinsic = parameters.first else {
            throw Unexpected(method: RPCMethod.submitExtrinsic)
        }
        locked { storedSubmissions.append(extrinsic) }
        switch answer {
        case .hash:
            return watched ? "watch" : try Data(hexStringSSF: extrinsic).blake2b32().toHex(includePrefix: true)
        case .lose, .refuse:
            throw AnswerLost()
        case .silence:
            return nil
        }
    }

    private func strings<P: Codable>(_ params: P?) -> [String] {
        guard let params, let data = try? JSONEncoder().encode(params),
              let decoded = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return decoded.compactMap { $0 as? String }
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }
}

extension TrackedOperationNode {
    /// Westend's Asset Hub, whose runtime has the staking and the nomination pools calls, with the block time of a
    /// relay chain. Decoding its metadata takes seconds, so the tests share it.
    static func staking() throws -> TrackedOperationNode {
        let runtime = try stakingRuntime.get()
        return TrackedOperationNode(chainId: runtime.chainId, runtime: runtime)
    }

    /// The same Asset Hub as it is: it names no block time.
    static func assetHub() throws -> TrackedOperationNode {
        let runtime = try AssetHubRuntimeFixture(name: "westend")
        return TrackedOperationNode(chainId: runtime.chainId, runtime: runtime)
    }

    /// A chain whose fixture runtime can encode `System.remark` only; `RemarkingExtrinsicService` submits that in
    /// place of SORA's calls.
    static func remarks(chainId: String) throws -> TrackedOperationNode {
        TrackedOperationNode(chainId: chainId, runtime: RemarkRuntime(factory: try remarkRuntime.get()))
    }

    /// `System.remark` with nothing in it, for the runtime of `remarks(chainId:)`.
    static func remark() throws -> RuntimeCall<JSON> {
        let function = try remarkRuntime.get().metadata.getFunction(from: "System", with: "remark")
        let argument = function?.arguments.first?.name ?? "remark"
        return RuntimeCall(
            moduleName: "System",
            callName: "remark",
            args: JSON.dictionaryValue([argument: .arrayValue([])])
        )
    }

    private static let stakingRuntime = Result { try AssetHubRuntimeFixture(name: "westend", minimumPeriod: 3000) }
    /// Version 14 names the signer's address type in the extrinsic parameters; the older fixture does not, and
    /// signing fails.
    private static let remarkRuntime = Result {
        try RuntimeCodingServiceStub.createWestendCodingFactory(metadataVersion: 14)
    }
}

private final class RemarkRuntime: RuntimeProviderProtocol {
    let snapshot: RuntimeSnapshot? = nil
    let runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    private let factory: RuntimeCoderFactoryProtocol

    init(factory: RuntimeCoderFactoryProtocol) {
        self.factory = factory
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot { throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { factory }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        let factory = factory
        return ClosureOperation { factory }
    }
}

/// Signs with a fixed signature, and counts what it signed.
final class TrackedOperationSigner: SigningWrapperProtocol {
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
        return try DummySigner(cryptoType: .sr25519).sign(originalData)
    }
}

/// The app's real `ExtrinsicService` for calls the fixture runtime cannot encode: each submission's own calls go to a
/// recording builder, and `System.remark` goes to the node in their place. It is signed with a fixed signature, since
/// the fixtures' wallets have no keys.
final class RemarkingExtrinsicService: ExtrinsicServiceProtocol {
    private let service: ExtrinsicService
    private let makeBuilder: () -> ExtrinsicBuilderProtocol

    init(node: TrackedOperationNode, account: AccountId, makeBuilder: @escaping () -> ExtrinsicBuilderProtocol) {
        service = node.makeService(account: account)
        self.makeBuilder = makeBuilder
    }

    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure,
        signer _: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion: @escaping ExtrinsicSubmitClosure
    ) {
        let makeBuilder = makeBuilder
        service.submit({ builder in
            _ = try closure(makeBuilder())
            return try builder.adding(call: TrackedOperationNode.remark())
        }, signer: TrackedOperationSigner(), runningIn: queue, completion: completion)
    }

    func estimateFee(
        _ closure: @escaping ExtrinsicBuilderClosure,
        runningIn queue: DispatchQueue,
        completion: @escaping EstimateFeeClosure
    ) {
        let result = FeeExtrinsicResult {
            _ = try closure(makeBuilder())
            return RuntimeDispatchInfo(feeValue: 7)
        }
        queue.async { completion(result) }
    }

    func estimateFee(
        _: @escaping ExtrinsicBuilderIndexedClosure,
        runningIn _: DispatchQueue,
        numberOfExtrinsics _: Int,
        completion: @escaping EstimateFeeIndexedClosure
    ) {
        XCTFail("One extrinsic is expected")
        completion([])
    }

    func submitAndWatch(
        _: @escaping ExtrinsicBuilderClosure,
        signer _: SigningWrapperProtocol,
        runningIn _: DispatchQueue,
        completion: @escaping ExtrinsicSubmitAndWatchClosure
    ) {
        XCTFail("No watch is expected")
        completion(.failure(TrackedOperationNode.AnswerLost()), nil)
    }
}

extension XCTestCase {
    /// Waits for `condition` without holding the main queue, where the screens' results arrive.
    func eventually(
        _ what: String,
        timeout: TimeInterval = 60,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while await !condition() {
            guard Date() < deadline else {
                return XCTFail("Never happened: \(what)", file: file, line: line)
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
