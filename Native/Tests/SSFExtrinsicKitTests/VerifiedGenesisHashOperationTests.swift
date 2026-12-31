import RobinHood
import RPCTestSupport
import SSFUtils
import XCTest

@testable import SSFExtrinsicKit

final class VerifiedGenesisHashOperationTests: XCTestCase {
    private let polkadot = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    private let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    func testNodeOfTheExpectedChainIsAcceptedAndAskedOnce() throws {
        let engine = node(genesis: "\"0x" + polkadot.uppercased() + "\"")
        let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)

        run(operation)

        XCTAssertEqual(try operation.extractNoCancellableResultData(), "0x" + polkadot)
        XCTAssertEqual(
            engine.requests,
            [.init(method: "chain_getBlockHash", params: "[\"0x00000000\"]")]
        )
    }

    func testNodeOfAnotherNetworkIsRefused() {
        let engine = node(genesis: "\"0x" + kusama + "\"")
        let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)

        run(operation)

        assertFailure(
            of: operation,
            is: .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
        )
    }

    func testNodeOfTheSameNetworkAfterAReGenesisIsRefused() {
        let regenesised = String(polkadot.dropLast()) + "4"
        let engine = node(genesis: "\"0x" + regenesised + "\"")
        let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)

        run(operation)

        assertFailure(
            of: operation,
            is: .mismatch(expected: "0x" + polkadot, reported: "0x" + regenesised)
        )
    }

    func testMalformedNodeAnswersAreRefused() {
        for answer in ["\"\"", "\"0x\"", "\"0x1234\"", "\"" + polkadot + "00\""] {
            let operation = VerifiedGenesisHashOperation(
                engine: node(genesis: answer),
                expectedGenesisHash: polkadot
            )

            run(operation)

            guard case let .failure(error)? = operation.result else {
                return XCTFail("\(answer) must fail")
            }
            guard case .malformedReportedHash? = error as? ExtrinsicGenesisHashError else {
                return XCTFail("\(answer) failed with \(error)")
            }
        }
    }

    func testAnswerThatIsNotAStringIsRefused() {
        for answer in ["null", "0", "{\"hash\":\"0x\(polkadot)\"}", "[\"0x\(polkadot)\"]"] {
            let operation = VerifiedGenesisHashOperation(
                engine: node(genesis: answer),
                expectedGenesisHash: polkadot
            )

            run(operation)

            guard case .failure? = operation.result else {
                return XCTFail("\(answer) must fail")
            }
        }
    }

    func testMalformedExpectationFailsWithoutAskingTheNode() {
        for expected in ["", "polkadot", "1", "0x" + String(polkadot.dropLast())] {
            let engine = node(genesis: "\"0x" + polkadot + "\"")
            let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: expected)

            run(operation)

            assertFailure(of: operation, is: .malformedExpectedHash(expected))
            XCTAssertTrue(engine.requests.isEmpty, "\(expected.debugDescription)")
        }
    }

    func testEngineFailureIsPassedOn() {
        let engine = ScriptedJSONRPCEngine { _ in .failure(JSONRPCEngineError.timeout) }
        let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)

        run(operation)

        guard case let .failure(error)? = operation.result else {
            return XCTFail("A node that does not answer must fail the operation")
        }
        XCTAssertEqual(error as? JSONRPCEngineError, .timeout)
    }

    func testCancelledOperationSendsNothingAndHasNoResult() {
        let engine = node(genesis: "\"0x" + polkadot + "\"")
        let operation = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)

        operation.cancel()
        run(operation)

        XCTAssertNil(operation.result)
        XCTAssertTrue(engine.requests.isEmpty)
    }

    func testDependentOperationCannotReadAnUncheckedHash() {
        let engine = node(genesis: "\"0x" + kusama + "\"")
        let genesis = VerifiedGenesisHashOperation(engine: engine, expectedGenesisHash: polkadot)
        let dependent = ClosureOperation<String> {
            try genesis.extractNoCancellableResultData()
        }
        dependent.addDependency(genesis)

        OperationQueue().addOperations([genesis, dependent], waitUntilFinished: true)

        guard case let .failure(error)? = dependent.result else {
            return XCTFail("The dependent operation must not receive a hash")
        }
        XCTAssertEqual(
            error as? ExtrinsicGenesisHashError,
            .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
        )
    }

    func testFactoryHandsOutTheVerifiedOperation() {
        let engine = node(genesis: "\"0x" + kusama + "\"")
        let factory = makeFactory(engine: engine, expectedGenesisHash: polkadot)

        let operation = factory.createGenesisBlockHashOperation()

        XCTAssertTrue(operation is VerifiedGenesisHashOperation)
        run(operation)
        assertFailure(
            of: operation,
            is: .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
        )
    }

    // MARK: - Helpers

    private func node(genesis answer: String) -> ScriptedJSONRPCEngine {
        ScriptedJSONRPCEngine { request in
            request.method == "chain_getBlockHash" ? .json(answer) : nil
        }
    }

    private func run<T>(_ operation: BaseOperation<T>) {
        OperationQueue().addOperations([operation], waitUntilFinished: true)
    }

    private func assertFailure(
        of operation: BaseOperation<String>,
        is expected: ExtrinsicGenesisHashError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .failure(error)? = operation.result else {
            return XCTFail("Expected \(expected), got \(String(describing: operation.result))", file: file, line: line)
        }
        XCTAssertEqual(error as? ExtrinsicGenesisHashError, expected, file: file, line: line)
    }
}
