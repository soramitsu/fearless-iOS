import IrohaCrypto
import RobinHood
import enum SSFExtrinsicKit.ExtrinsicSubmissionTrackingError
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class CovFExtrinsicCallbacksTests: XCTestCase {
    private static let chainId = String(repeating: "5e", count: 32)

    override func setUp() {
        super.setUp()
        SubstratePendingSendTestJournal.reset()
    }

    override func tearDown() {
        SubstratePendingSendTestJournal.reset()
        super.tearDown()
    }

    func testSingleFeeDeliversSuccessFailureAndMissingResultOnRequestedQueue() throws {
        for mode in 0 ..< 3 {
            let fixture = try CovFExtrinsicFixture()
            let done = expectation(description: "fee \(mode)")
            fixture.service.estimateFee({ $0 }, runningIn: .main) { result in
                XCTAssertTrue(Thread.isMainThread)
                if mode == 0 { XCTAssertEqual(try? result.get().fee, "42") }
                else { XCTAssertNotNil(covFFailure(result)) }
                done.fulfill()
            }
            let result: Result<RuntimeDispatchInfo, Error>? = mode == 0 ? .success(RuntimeDispatchInfo(feeValue: 42))
                : mode == 1 ? .failure(fixture.error) : nil
            try fixture.manager.complete(result)
            wait(for: [done], timeout: 5)
            XCTAssertEqual(fixture.manager.batches.count, 1)
        }
    }

    func testIndexedFeesReplicateParentFailureForEveryExtrinsic() throws {
        for mode in 0 ..< 3 {
            let fixture = try CovFExtrinsicFixture()
            let done = expectation(description: "fees \(mode)")
            fixture.service.estimateFee({ builder, _ in builder }, runningIn: .main, numberOfExtrinsics: 2) { result in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(result.count, 2)
                if mode == 0 { XCTAssertEqual(result.compactMap { try? $0.get().fee }, ["42", "43"]) }
                else { result.forEach { XCTAssertNotNil(covFFailure($0)) } }
                done.fulfill()
            }
            let values: [FeeExtrinsicResult] = [.success(RuntimeDispatchInfo(feeValue: 42)), .success(RuntimeDispatchInfo(feeValue: 43))]
            let result: Result<[FeeExtrinsicResult], Error>? = mode == 0 ? .success(values) : mode == 1 ? .failure(fixture.error) : nil
            try fixture.manager.complete(result)
            wait(for: [done], timeout: 5)
        }
    }

    func testSubmitDeliversTheHashOrTheNodesRefusalOnRequestedQueue() throws {
        let refusal = SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Inability to pay some fees")
        for answer in [TrackedOperationNode.Answer.hash, .refuse(refusal)] {
            SubstratePendingSendTestJournal.reset()
            let node = try TrackedOperationNode.remarks(chainId: Self.chainId)
            node.answer = answer
            let done = expectation(description: "submit \(answer)")
            node.makeService(account: CovFFixtures.account).submit(
                { try $0.adding(call: TrackedOperationNode.remark()) }, signer: TrackedOperationSigner(), runningIn: .main
            ) { result in
                XCTAssertTrue(Thread.isMainThread)
                if case .hash = answer { XCTAssertEqual(try? result.get(), try? node.hash(at: 0)) }
                else { XCTAssertEqual((covFFailure(result) as? SSFUtils.JSONRPCError)?.code, refusal.code) }
                done.fulfill()
            }
            wait(for: [done], timeout: 30)
        }
    }

    func testSubmitAndWatchDeliversTheSubscriptionAndTheExtrinsicOrNothing() throws {
        let refusal = SSFUtils.JSONRPCError(message: "Invalid Transaction", code: 1010, data: "Inability to pay some fees")
        for answer in [TrackedOperationNode.Answer.hash, .refuse(refusal)] {
            SubstratePendingSendTestJournal.reset()
            let node = try TrackedOperationNode.remarks(chainId: Self.chainId)
            node.answer = answer
            let done = expectation(description: "watch \(answer)")
            node.makeService(account: CovFFixtures.account).submitAndWatch(
                { try $0.adding(call: TrackedOperationNode.remark()) }, signer: TrackedOperationSigner(), runningIn: .main
            ) { result, extrinsic in
                XCTAssertTrue(Thread.isMainThread)
                if case .hash = answer {
                    XCTAssertEqual(try? result.get(), "watch")
                    XCTAssertEqual(extrinsic, node.taken.first)
                    XCTAssertNotNil(extrinsic)
                } else {
                    XCTAssertEqual((covFFailure(result) as? SSFUtils.JSONRPCError)?.code, refusal.code)
                    XCTAssertNil(extrinsic)
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 30)
        }
    }

    /// Operations that end without a result were cancelled before anything was sent, so nothing holds the account.
    @MainActor
    func testACancelledSubmissionIsReportedAndHoldsNothing() async throws {
        let manager = CovFCallbackOperations()
        let service = try ExtrinsicService(
            accountId: CovFFixtures.account, chainFormat: .substrate(42), cryptoType: .sr25519,
            runtimeRegistry: TrackedOperationNode.remarks(chainId: Self.chainId).runtime, engine: MockConnection(),
            expectedGenesisHash: Self.chainId, operationManager: manager
        )
        let results = CovFSubmitResults()
        service.submit({ $0 }, signer: CovFUnusedSigner(), runningIn: .main) { results.values.append($0) }
        await eventually("the submission is enqueued") { manager.batches.count == 1 }

        try manager.complete(Result<SubmittedExtrinsic, Error>?.none)

        await eventually("the result is delivered") { results.values.count == 1 }
        XCTAssertTrue(try covFFailure(XCTUnwrap(results.values.first)) is BaseOperationError)
        XCTAssertTrue(SubstratePendingSendTestJournal.isEmpty)
    }

    /// A lost answer must hold the account on its chain. A service that was told no chain cannot do that, and sends
    /// nothing.
    func testAServiceThatNamesNoChainSubmitsNothing() throws {
        let fixture = try CovFExtrinsicFixture()
        for watch in [false, true] {
            let done = expectation(description: "refused, watch: \(watch)")
            let finish: (Result<String, Error>) -> Void = { result in
                XCTAssertEqual(covFFailure(result) as? ExtrinsicSubmissionTrackingError, .unsupported)
                done.fulfill()
            }
            if watch {
                fixture.service.submitAndWatch({ $0 }, signer: CovFUnusedSigner(), runningIn: .main) { result, _ in finish(result) }
            } else {
                fixture.service.submit({ $0 }, signer: CovFUnusedSigner(), runningIn: .main, completion: finish)
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertTrue(fixture.manager.batches.isEmpty)
    }

    func testFeeProxyCoalescesInFlightRequestThenReplaysCachedSuccess() throws {
        let fixture = try CovFExtrinsicFixture()
        let proxy = ExtrinsicFeeProxy()
        let delegate = CovFFeeDelegate()
        proxy.delegate = delegate
        for _ in 0 ..< 2 { proxy.estimateFee(using: fixture.service, reuseIdentifier: "fee") { $0 } }
        XCTAssertEqual(fixture.manager.batches.count, 1)
        XCTAssertTrue(delegate.results.isEmpty)
        let done = expectation(description: "estimated")
        delegate.onResult = { done.fulfill() }
        try fixture.manager.complete(Result<RuntimeDispatchInfo, Error>.success(RuntimeDispatchInfo(feeValue: 42)))
        wait(for: [done], timeout: 5)
        delegate.onResult = nil
        proxy.estimateFee(using: fixture.service, reuseIdentifier: "fee") { $0 }
        XCTAssertEqual(fixture.manager.batches.count, 1)
        XCTAssertEqual(delegate.identifiers, ["fee", "fee"])
        XCTAssertEqual(delegate.results.compactMap { try? $0.get().fee }, ["42", "42"])
    }

    func testFeeProxyRetriesAfterFailureAndSeparatesIdentifiers() throws {
        let fixture = try CovFExtrinsicFixture()
        let proxy = ExtrinsicFeeProxy()
        let delegate = CovFFeeDelegate()
        proxy.delegate = delegate
        let done = expectation(description: "failed")
        delegate.onResult = { done.fulfill() }
        proxy.estimateFee(using: fixture.service, reuseIdentifier: "fee") { $0 }
        try fixture.manager.complete(Result<RuntimeDispatchInfo, Error>.failure(fixture.error))
        wait(for: [done], timeout: 5)
        XCTAssertThrowsError(try XCTUnwrap(delegate.results.first).get()) { XCTAssertEqual($0 as NSError, fixture.error) }
        proxy.estimateFee(using: fixture.service, reuseIdentifier: "fee") { $0 }
        proxy.estimateFee(using: fixture.service, reuseIdentifier: "other") { $0 }
        XCTAssertEqual(fixture.manager.batches.count, 3)
    }
}

private final class CovFExtrinsicFixture {
    let manager = CovFCallbackOperations()
    let error = NSError(domain: "extrinsic", code: 9)
    let service: ExtrinsicService
    init() throws {
        service = ExtrinsicService(accountId: CovFFixtures.account, chainFormat: .substrate(42), cryptoType: .sr25519,
                                   runtimeRegistry: try CovFFixtures.runtime(path: .activeEra, type: "u32", definitions: #"{"types":{}}"#),
                                   engine: MockConnection(), operationManager: manager)
    }
}

private final class CovFCallbackOperations: OperationManagerProtocol {
    var batches: [[Operation]] = []
    func enqueue(operations: [Operation], in _: OperationMode) { batches.append(operations) }
    func complete<T>(_ result: Result<T, Error>?) throws {
        let target = try XCTUnwrap(batches.last?.last as? BaseOperation<T>)
        XCTAssertNotNil(target.completionBlock)
        target.result = result
        target.completionBlock?()
    }
}

private final class CovFSubmitResults {
    var values: [Result<String, Error>] = []
}

private final class CovFUnusedSigner: SigningWrapperProtocol {
    func sign(_: Data) throws -> IRSignatureProtocol {
        XCTFail("Callback tests should not sign")
        throw NSError(domain: "unused signer", code: 1)
    }
}

private final class CovFFeeDelegate: ExtrinsicFeeProxyDelegate {
    var identifiers: [String] = []
    var results: [Result<RuntimeDispatchInfo, Error>] = []
    var onResult: (() -> Void)?
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>, for identifier: ExtrinsicFeeId) {
        identifiers.append(identifier)
        results.append(result)
        onResult?()
    }
}
