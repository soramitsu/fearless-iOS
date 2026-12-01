import XCTest
@testable import fearless

final class BridgeRuntimeNegotiationTests: XCTestCase {
    func testRetiredBridgeCannotNegotiateByMatchingItsSpellingAlone() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module()])
        await assertRejected(runtime)
        XCTAssertEqual(runtime.fetches, 1)
    }

    func testCaseInsensitiveMatchingCannotAuthorizeAnUnpinnedCall() async throws {
        let runtime = try BridgeRuntimeProbe(modules: [BridgeRuntimeProbe.module(
            "BRIDGE_PROXY", calls: [BridgeRuntimeProbe.call(
                "BURN", arguments: ["NETWORK_ID", "ASSET_ID", "RECIPIENT", "AMOUNT"]
            )]
        )])
        await assertRejected(runtime)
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
        let factory = try CrossChainReviewedRouteTests.liberlandCoderFactory()
        let definition = try BridgeContractModels.definition { $0.execution.runtimeCall == .liberlandSoraBridgeAppBurn }
        let result = try ReviewedCrossChainRuntimeNegotiator().negotiate(
            factory: factory, specVersion: 34, descriptor: definition.execution
        )
        XCTAssertEqual(result.moduleName.lowercased(), "sorabridgeapp")
        XCTAssertEqual(result.callName.lowercased(), "burn")
        XCTAssertEqual(result.callIndex, ReviewedXcmRouteRegistry.liberlandSoraBridgeAppBurnIndex)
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
