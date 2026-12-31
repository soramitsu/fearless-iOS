import Foundation
import IrohaCrypto
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils
import XCTest
import enum SSFExtrinsicKit.ExtrinsicGenesisHashError
import class SSFExtrinsicKit.VerifiedGenesisHashOperation

@testable import fearless

/// A node that serves another network (or the same network after a re-genesis) must not get a
/// signature, a fee quote or a submission from any extrinsic service of the wallet.
final class ExtrinsicGenesisBindingTests: XCTestCase {
    private let polkadot = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    private let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    // MARK: - ExtrinsicOperationFactory

    func testSubmitIsRefusedBeforeAnythingIsSignedOrSent() {
        let engine = ScriptedNodeEngine(genesis: kusama)
        let signer = RecordingSigningWrapper()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = submission(factory, signer: signer, method: .submit)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
        XCTAssertTrue(signer.payloads.isEmpty, "Nothing may reach the signer")
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    func testSubmitAndWatchIsRefusedBeforeAnythingIsSignedOrSent() {
        let engine = ScriptedNodeEngine(genesis: kusama)
        let signer = RecordingSigningWrapper()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = submission(factory, signer: signer, method: .submitAndWatch)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
        XCTAssertTrue(signer.payloads.isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitAndWatchExtrinsic).isEmpty)
    }

    func testFeeEstimateIsRefusedAndNeverAsksTheNodeForAQuote() {
        let engine = ScriptedNodeEngine(genesis: kusama)
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.estimateFeeOperation({ $0 })
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }

    func testMatchingNodeGetsPastTheGenesisCheck() {
        // With the right network the failure is the unavailable runtime, not the genesis hash.
        let engine = ScriptedNodeEngine(genesis: polkadot)
        let signer = RecordingSigningWrapper()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = submission(factory, signer: signer, method: .submit)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        guard case let .failure(error)? = wrapper.targetOperation.result else {
            return XCTFail("The runtime is unavailable, so this cannot succeed")
        }
        XCTAssertTrue(error is RuntimeUnavailable, "\(error)")
        XCTAssertTrue(signer.payloads.isEmpty)
    }

    func testGenesisOperationOfTheFactoryIsVerified() {
        let matching = makeFactory(
            engine: ScriptedNodeEngine(genesis: polkadot),
            expectedGenesisHash: polkadot
        ).createGenesisBlockHashOperation()
        let foreign = makeFactory(
            engine: ScriptedNodeEngine(genesis: kusama),
            expectedGenesisHash: polkadot
        ).createGenesisBlockHashOperation()

        OperationQueue().addOperations([matching, foreign], waitUntilFinished: true)

        XCTAssertTrue(matching is VerifiedGenesisHashOperation)
        guard case let .success(hash)? = matching.result else {
            return XCTFail("The node of the expected chain must be accepted")
        }
        XCTAssertEqual(hash, "0x" + polkadot)
        assertMismatch(foreign.result)
    }

    func testMalformedCatalogIdFailsClosedWithoutAskingTheNode() {
        let engine = ScriptedNodeEngine(genesis: polkadot)
        let factory = makeFactory(engine: engine, expectedGenesisHash: "polkadot")

        let wrapper = factory.estimateFeeOperation({ $0 })
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        guard case let .failure(error)? = wrapper.targetOperation.result else {
            return XCTFail("A chain id that is not a genesis hash can never be signed for")
        }
        XCTAssertEqual(error as? ExtrinsicGenesisHashError, .malformedExpectedHash("polkadot"))
        let genesisRequests = engine.requests(for: RPCMethod.getBlockHash)
            .filter { $0.params == "[\"0x00000000\"]" }
        XCTAssertTrue(genesisRequests.isEmpty, "The node is not asked for a genesis hash")
        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }

    // MARK: - ExtrinsicService

    func testServiceTakesTheExpectedGenesisHash() {
        let engine = ScriptedNodeEngine(genesis: kusama)
        let service = ExtrinsicService(
            accountId: Data(repeating: 1, count: 32),
            chainFormat: .substrate(0),
            cryptoType: .sr25519,
            runtimeRegistry: UnavailableRuntime(),
            engine: engine,
            expectedGenesisHash: polkadot,
            operationManager: OperationManager()
        )
        let finished = expectation(description: "fee estimate finished")
        var outcome: FeeExtrinsicResult?

        service.estimateFee({ $0 }, runningIn: .main) { result in
            outcome = result
            finished.fulfill()
        }

        wait(for: [finished], timeout: 30)
        assertMismatch(outcome)
        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }

    // MARK: - Send

    func testSendBindsTheSubstrateServiceToTheCatalogChainId() throws {
        let engine = ScriptedNodeEngine(genesis: kusama)
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let signer = RecordingSigner()
        let service = SendDepencyContainer.makeSubstrateExtrinsicService(
            accountResponse: makeAccountResponse(),
            chain: chain,
            runtimeService: UnavailableRuntime(),
            connection: engine,
            operationManager: OperationManager()
        )

        let finished = expectation(description: "submit finished")
        var outcome: Result<String, Error>?
        service.submit({ $0 }, signer: signer, runningIn: .global()) { result in
            outcome = result
            finished.fulfill()
        }

        wait(for: [finished], timeout: 30)
        assertMismatch(outcome, expected: chain.chainId)
        XCTAssertTrue(signer.payloads.isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    // MARK: - Presentation

    func testRefusalIsPresentedAsAWrongNodeAlert() {
        let error = ExtrinsicGenesisHashError.mismatch(
            expected: "0x" + polkadot,
            reported: "0x" + kusama
        )

        let content = error.toErrorContent(for: Locale(identifier: "en"))

        XCTAssertEqual(content.title, "Node is unavailable")
        XCTAssertTrue(content.message.hasPrefix("This node serves a different network"))
    }

    func testEveryShippedLocaleHasTheWrongNodeMessage() {
        let english = R.string.localizable.networkIssueNodeWrongNetwork(preferredLanguages: ["en"])

        for language in ["id", "ja", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            let message = R.string.localizable.networkIssueNodeWrongNetwork(
                preferredLanguages: [language]
            )
            XCTAssertFalse(message.isEmpty, language)
            XCTAssertNotEqual(message, english, "\(language) falls back to English")
        }
    }

    // MARK: - Helpers

    private func makeFactory(
        engine: JSONRPCEngine,
        expectedGenesisHash: String
    ) -> ExtrinsicOperationFactory {
        ExtrinsicOperationFactory(
            accountId: Data(repeating: 1, count: 32),
            chainFormat: .substrate(0),
            cryptoType: .sr25519,
            runtimeRegistry: UnavailableRuntime(),
            engine: engine,
            expectedGenesisHash: expectedGenesisHash,
            eraOperationFactory: FixedEraOperationFactory()
        )
    }

    private func submission(
        _ factory: ExtrinsicOperationFactory,
        signer: SigningWrapperProtocol,
        method: ExtrinsicSubmissionMethod
    ) -> CompoundOperationWrapper<SubmittedExtrinsic> {
        factory.submissionOperation({ $0 }, signer: signer, method: method) { _ in
            XCTFail("An extrinsic that is not signed is not recorded either")
        }
    }

    private func makeAccountResponse() -> ChainAccountResponse {
        ChainAccountResponse(
            chainId: polkadot,
            accountId: Data(repeating: 1, count: 32),
            publicKey: Data(repeating: 1, count: 32),
            name: "test",
            cryptoType: .sr25519,
            addressPrefix: 0,
            isEthereumBased: false,
            isChainAccount: false,
            walletId: "wallet"
        )
    }

    private func assertMismatch<T>(
        _ result: Result<T, Error>?,
        expected: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error)? = result else {
            return XCTFail(
                "Expected a genesis mismatch, got \(String(describing: result))",
                file: file,
                line: line
            )
        }
        XCTAssertEqual(
            error as? ExtrinsicGenesisHashError,
            .mismatch(expected: "0x" + (expected ?? polkadot).lowercased(), reported: "0x" + kusama),
            file: file,
            line: line
        )
    }
}

// MARK: - Doubles

private struct RuntimeUnavailable: Error {}

private final class UnavailableRuntime: RuntimeCodingServiceProtocol {
    var snapshot: RuntimeSnapshot? { nil }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        let operation = BaseOperation<RuntimeCoderFactoryProtocol>()
        operation.result = .failure(RuntimeUnavailable())
        return operation
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        throw RuntimeUnavailable()
    }
}

/// Era parameters without any node round trip, so the tests only see what the genesis hash does.
private final class FixedEraOperationFactory: ExtrinsicEraOperationFactoryProtocol {
    func createOperation(
        from _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol
    ) -> CompoundOperationWrapper<ExtrinsicEraParameters> {
        CompoundOperationWrapper.createWithResult(
            ExtrinsicEraParameters(blockNumber: 100, extrinsicEra: .mortal(period: 64, phase: 36))
        )
    }
}

private final class RecordingSigningWrapper: SigningWrapperProtocol {
    struct Refused: Error {}

    var mutationAuthorization: MutationOperationAuthorization? { nil }

    private let lock = NSLock()
    private var recorded: [Data] = []

    var payloads: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        lock.lock()
        recorded.append(originalData)
        lock.unlock()

        throw Refused()
    }
}

private final class RecordingSigner: TransactionSignerProtocol {
    struct Refused: Error {}

    private let lock = NSLock()
    private var recorded: [Data] = []

    var payloads: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        lock.lock()
        recorded.append(originalData)
        lock.unlock()

        throw Refused()
    }
}
