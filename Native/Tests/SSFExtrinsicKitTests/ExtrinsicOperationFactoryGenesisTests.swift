import RobinHood
import RPCTestSupport
import SSFUtils
import XCTest

@testable import SSFExtrinsicKit

/// A node that serves another network must not be able to obtain a signature, a fee quote or a
/// submission, whatever the rest of the extrinsic looks like.
final class ExtrinsicOperationFactoryGenesisTests: XCTestCase {
    private let polkadot = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    private let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    func testSubmitIsRefusedBeforeAnythingIsSignedOrSent() {
        let engine = scriptedNode(genesis: kusama)
        let signer = RefusingSigner()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.submit({ $0 }, signer: signer)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
        XCTAssertTrue(signer.payloads.isEmpty, "Nothing may reach the signer")
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitAndWatchExtrinsic).isEmpty)
    }

    func testBatchSubmitIsRefusedForEveryExtrinsic() throws {
        let engine = scriptedNode(genesis: kusama)
        let signer = RefusingSigner()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.submit({ builder, _ in builder }, signer: signer, numberOfExtrinsics: 3)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        let results = try wrapper.targetOperation.extractNoCancellableResultData()
        XCTAssertEqual(results.count, 3)
        results.forEach { assertMismatch($0) }
        XCTAssertTrue(signer.payloads.isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    func testSubmitAndWatchIsRefusedBeforeAnythingIsSignedOrSent() {
        let engine = scriptedNode(genesis: kusama)
        let signer = RefusingSigner()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.submitAndWatch({ $0 }, signer: signer)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        guard case let .success(outcome)? = wrapper.targetOperation.result else {
            return XCTFail("The wrapper reports the refusal as the submission result")
        }
        assertMismatch(outcome.result)
        XCTAssertTrue(signer.payloads.isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitAndWatchExtrinsic).isEmpty)
    }

    func testFeeEstimationIsRefusedAndNeverAsksTheNodeForAQuote() {
        let engine = scriptedNode(genesis: kusama)
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.estimateFeeOperation({ $0 })
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }

    func testTheGenesisIsCheckedBeforeTheRestOfTheExtrinsicIsAssembled() {
        // The nonce cannot be read and the runtime is unavailable, yet the refusal is about the
        // network: the genesis hash is the first thing the extrinsic operation looks at.
        let engine = ScriptedJSONRPCEngine { request in
            request.method == "chain_getBlockHash" ? .json("\"0x\(self.kusama)\"") : nil
        }
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.submit({ $0 }, signer: RefusingSigner())
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        assertMismatch(wrapper.targetOperation.result)
    }

    func testMatchingNodeGetsPastTheGenesisCheck() {
        // With the right network the failure is the unavailable runtime, not the genesis hash.
        let engine = scriptedNode(genesis: polkadot)
        let signer = RefusingSigner()
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let wrapper = factory.submit({ $0 }, signer: signer)
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        guard case let .failure(error)? = wrapper.targetOperation.result else {
            return XCTFail("The runtime is unavailable, so this cannot succeed")
        }
        XCTAssertTrue(error is UnavailableRuntimeRegistry.Unavailable, "\(error)")
        XCTAssertTrue(signer.payloads.isEmpty)
    }

    func testPublicServiceTakesTheExpectedGenesisHash() {
        let engine = scriptedNode(genesis: kusama)
        let service = ExtrinsicService(
            accountId: Data(repeating: 1, count: 32),
            chainFormat: .sfSubstrate(0),
            cryptoType: .sr25519,
            runtimeRegistry: UnavailableRuntimeRegistry(),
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

    // MARK: - Helpers

    private func assertMismatch<T>(
        _ result: Result<T, Error>?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error)? = result else {
            return XCTFail("Expected a genesis mismatch, got \(String(describing: result))", file: file, line: line)
        }
        XCTAssertEqual(
            error as? ExtrinsicGenesisHashError,
            .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama),
            file: file,
            line: line
        )
    }
}
