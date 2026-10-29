import XCTest
@testable import fearless

final class BridgeRuntimeNegotiationTests: XCTestCase {
    func testNegotiationNormalizesNamesButReturnsActualRuntimeSpelling() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module()])
        let result = try await negotiate(runtime)
        XCTAssertEqual(result, .init(moduleName: "bridge_proxy", callName: "burn", specVersion: 7))
        XCTAssertEqual(runtime.fetches, 1)
    }

    func testUppercaseModuleCallAndArgumentsRetainTheirRuntimeSpelling() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(
            "BRIDGE_PROXY", calls: [BridgeRuntimeProbe.call(
                "BURN", arguments: ["NETWORK_ID", "ASSET_ID", "RECIPIENT", "AMOUNT"]
            )]
        )])
        let result = try await negotiate(runtime)
        XCTAssertEqual(result.moduleName, "BRIDGE_PROXY")
        XCTAssertEqual(result.callName, "BURN")
    }

    func testMissingSnapshotStopsBeforeFetchingACoder() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module()])
        runtime.snapshot = nil
        await assertRejected(runtime, as: .runtimeUnavailable)
        XCTAssertEqual(runtime.fetches, 0)
    }

    func testMissingReviewedModuleCannotNegotiateAnotherPallet() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module("balances")])
        await assertRejected(runtime)
    }

    func testDuplicateNormalizedModuleNamesAreAmbiguous() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [
            BridgeRuntimeProbe.module("bridge_proxy"), BridgeRuntimeProbe.module("BridgeProxy", index: 2)
        ])
        await assertRejected(runtime)
    }

    func testModuleWithoutCallsDoesNotNegotiate() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(calls: nil)])
        await assertRejected(runtime)
    }

    func testDifferentRuntimeCallCannotBeSubstitutedForBurn() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [
            BridgeRuntimeProbe.module(calls: [BridgeRuntimeProbe.call("mint")])
        ])
        await assertRejected(runtime)
    }

    func testDuplicateNormalizedBurnCallsAreAmbiguous() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(calls: [
            BridgeRuntimeProbe.call("burn"), BridgeRuntimeProbe.call("B_URN")
        ])])
        await assertRejected(runtime)
    }

    func testReorderedArgumentsAreRejectedEvenWhenEveryNameExists() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(calls: [BridgeRuntimeProbe.call(
            arguments: ["asset_id", "network_id", "recipient", "amount"]
        )])])
        await assertRejected(runtime)
    }

    func testMissingAndExtraArgumentsAreRejected() async throws {
        let invalidArguments = [
            ["network_id", "asset_id", "recipient"], ["network_id", "asset_id", "recipient", "amount", "memo"]
        ]
        for names in invalidArguments {
            let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(calls: [BridgeRuntimeProbe.call(
                arguments: names
            )])])
            await assertRejected(runtime)
        }
    }

    func testCoderFetchFailureIsPreserved() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module()])
        runtime.failure = BridgeContractFailure.runtime
        do {
            _ = try await negotiate(runtime)
            XCTFail("Expected runtime retrieval failure")
        } catch {
            XCTAssertEqual(error as? BridgeContractFailure, .runtime)
        }
        XCTAssertEqual(runtime.fetches, 1)
    }

    func testLiberlandDescriptorSelectsItsOwnPallet() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module("SoraBridgeApp")], spec: 19)
        let definition = try BridgeContractModels.definition { $0.execution.runtimeCall == .liberlandSoraBridgeAppBurn }
        let result = try await ReviewedCrossChainRuntimeNegotiator().negotiate(
            runtime: runtime, descriptor: definition.execution
        )
        XCTAssertEqual(result, .init(moduleName: "SoraBridgeApp", callName: "burn", specVersion: 19))
    }

    private func negotiate(_ runtime: BridgeRuntimeProbe) async throws -> ReviewedCrossChainRuntimeCapability {
        try await ReviewedCrossChainRuntimeNegotiator().negotiate(
            runtime: runtime, descriptor: BridgeContractModels.definition().execution
        )
    }

    private func assertRejected(
        _ runtime: BridgeRuntimeProbe, as expected: ReviewedCrossChainSubmissionError = .runtimeCallUnavailable
    ) async {
        do {
            _ = try await negotiate(runtime)
            XCTFail("Unreviewed runtime shape must not produce a capability")
        } catch {
            XCTAssertEqual(error as? ReviewedCrossChainSubmissionError, expected)
        }
    }
}
