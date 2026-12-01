import BigInt
import Foundation
import SSFUtils
import XCTest
@testable import fearless

final class BridgeCallEncodingTests: XCTestCase {
    func testSoraToKusamaRelayEncodesParentAndSingleAccountJunction() throws {
        let route = try BridgeContractModels.definition { $0.originSymbol == "KSM" }
        let args = try BridgeContractModels.arguments(route)
        assertJSON(args["networkId"], equals: ["Sub", ["Kusama", NSNull()]])
        assertJSON(args["recipient"], equals: ["Parachain", ["V3", [
            "parents": "1", "interior": ["X1", ["AccountId32", [
                "network": ["Kusama", NSNull()], "id": Array(repeating: "49", count: 32)
            ]]]
        ]]])
        XCTAssertEqual(args["amount"] as? String, "123")
    }

    func testSoraToPolkadotRelayUsesItsOwnJunctionNetwork() throws {
        let args = try BridgeContractModels.arguments(BridgeContractModels.definition())
        assertJSON(args["networkId"], equals: ["Sub", ["Polkadot", NSNull()]])
        assertJSON(args["recipient"], equals: ["Parachain", ["V3", [
            "parents": "1", "interior": ["X1", ["AccountId32", [
                "network": ["Polkadot", NSNull()], "id": Array(repeating: "49", count: 32)
            ]]]
        ]]])
    }

    func testSoraToParachainEncodesParachainBeforeTheAccount() throws {
        let original = try BridgeContractModels.definition()
        let route = BridgeContractModels.replacing(
            original, network: .polkadot, recipient: .parachain(paraId: 2034, accountNetwork: .polkadot)
        )
        let args = try BridgeContractModels.arguments(route)
        assertJSON(args["recipient"], equals: ["Parachain", ["V3", [
            "parents": "0", "interior": ["X2", [
                ["Parachain", "2034"], ["AccountId32", [
                    "network": ["Polkadot", NSNull()], "id": Array(repeating: "49", count: 32)
                ]]
            ]]
        ]]])
    }

    func testSoraToLiberlandEncodesTheDirectAccountVariant() throws {
        let route = try BridgeContractModels.definition {
            $0.originChainId == ReviewedXcmRouteRegistry.soraChainId && $0.execution.recipient == .liberland
        }
        let args = try BridgeContractModels.arguments(route)
        assertJSON(args["networkId"], equals: ["Sub", ["Liberland", NSNull()]])
        assertJSON(args["recipient"], equals: ["Liberland", BridgeContractModels.account.base64EncodedString()])
    }

    func testLiberlandAssetToSoraKeepsItsNumericAssetIdentity() throws {
        let route = try BridgeContractModels.definition {
            if case .liberlandAsset = $0.execution.asset { return true }
            return false
        }
        let args = try BridgeContractModels.arguments(route)
        guard case let .liberlandAsset(value) = route.execution.asset else { return XCTFail("Wrong fixture route") }
        assertJSON(args["assetId"], equals: ["Asset", value])
        assertJSON(args["networkId"], equals: ["Mainnet", NSNull()])
        assertJSON(args["recipient"], equals: ["Sora", BridgeContractModels.account.base64EncodedString()])
    }

    func testLiberlandNativeAssetUsesTheDedicatedLldVariant() throws {
        let route = try BridgeContractModels.definition { $0.execution.asset == .liberlandNativeLLD }
        let args = try BridgeContractModels.arguments(route)
        assertJSON(args["assetId"], equals: ["LLD", NSNull()])
        assertJSON(args["recipient"], equals: ["Sora", BridgeContractModels.account.base64EncodedString()])
    }

    func testAmountLargerThanUInt64IsEncodedWithoutPrecisionLoss() throws {
        let amount = try XCTUnwrap(BigUInt("340282366920938463463374607431768211455"))
        let args = try BridgeContractModels.arguments(BridgeContractModels.definition(), amount: amount)
        XCTAssertEqual(args["amount"] as? String, amount.description)
    }

    func testSoraCurrencyIdentityIsPreservedInTheEncodedCall() throws {
        let route = try BridgeContractModels.definition()
        let args = try BridgeContractModels.arguments(route)
        guard case let .soraAsset(currency) = route.execution.asset else { return XCTFail("Wrong fixture asset") }
        let asset = try XCTUnwrap(args["assetId"] as? [String: Any])
        let code = try XCTUnwrap(asset["code"] as? [String])
        let bytes = try code.map { try XCTUnwrap(UInt8($0)) }
        XCTAssertEqual(bytes.count, 32)
        XCTAssertEqual(Data(bytes).toHex(includePrefix: true), currency)
    }

    func testWrongLengthDestinationAccountIsRejectedBeforeBuilding() throws {
        for length in [0, 20, 31, 33] {
            XCTAssertThrowsError(try BridgeContractModels.arguments(
                BridgeContractModels.definition(), account: Data(repeating: 1, count: length)
            )) { error in
                XCTAssertEqual(error as? ReviewedCrossChainSubmissionError, .invalidRecipient)
            }
        }
    }

    func testZeroAmountIsReportedAsAnAmountErrorRatherThanAnAddressError() throws {
        let route = try BridgeContractModels.definition()
        XCTAssertThrowsError(try BridgeContractModels.arguments(route, amount: 0)) { error in
            XCTAssertEqual(error as? ReviewedCrossChainSubmissionError, .invalidAmount)
        }
    }

    func testSoraCallRejectsALiberlandAssetDescriptor() throws {
        let route = BridgeContractModels.replacing(
            try BridgeContractModels.definition(), asset: .liberlandAsset(currencyId: "1")
        )
        assertRejected(route)
    }

    func testSoraCallRejectsADirectSoraRecipient() throws {
        assertRejected(BridgeContractModels.replacing(try BridgeContractModels.definition(), recipient: .sora))
    }

    func testLiberlandCallRejectsTheWrongNetwork() throws {
        let original = try BridgeContractModels.definition { $0.execution.asset == .liberlandNativeLLD }
        assertRejected(BridgeContractModels.replacing(original, network: .kusama))
    }

    func testLiberlandCallRejectsTheWrongRecipientVariant() throws {
        let original = try BridgeContractModels.definition { $0.execution.asset == .liberlandNativeLLD }
        assertRejected(BridgeContractModels.replacing(original, recipient: .liberland))
    }

    func testLiberlandCallRejectsASoraAssetDescriptor() throws {
        let original = try BridgeContractModels.definition { $0.execution.asset == .liberlandNativeLLD }
        assertRejected(BridgeContractModels.replacing(original, asset: .soraAsset(currencyId: "invalid")))
    }

    func testBuilderFailureReachesTheCallerWithoutSubstitutingASecondCall() throws {
        let capture = BridgeCallCapture()
        capture.failure = BridgeContractFailure.builder
        let builder = try ReviewedCrossChainCallBuilder().builder(
            definition: BridgeContractModels.definition(),
            capability: .init(moduleName: "ResolvedBridge", callName: "burn", specVersion: 7, callIndex: .init(palletIndex: 1, callIndex: 0)),
            destinationAccountId: BridgeContractModels.account, amount: 1
        )
        XCTAssertThrowsError(try builder(capture)) { error in
            XCTAssertEqual(error as? BridgeContractFailure, .builder)
        }
        XCTAssertTrue(capture.calls.isEmpty)
    }

    private func assertRejected(_ route: ReviewedXcmRouteDefinition) {
        XCTAssertThrowsError(try BridgeContractModels.arguments(route)) { error in
            XCTAssertEqual(error as? ReviewedCrossChainSubmissionError, .unreviewedRoute)
        }
    }

    private func assertJSON(_ actual: Any?, equals expected: Any) {
        guard let actual = actual else { return XCTFail("Missing encoded runtime argument") }
        do {
            let left = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys, .fragmentsAllowed])
            let right = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys, .fragmentsAllowed])
            XCTAssertEqual(String(data: left, encoding: .utf8), String(data: right, encoding: .utf8))
        } catch { XCTFail("Invalid runtime argument JSON: \(error)") }
    }

    func testInvalidRecipientStillTakesPrecedenceWhenAmountIsAlsoZero() throws {
        XCTAssertThrowsError(try BridgeContractModels.arguments(
            BridgeContractModels.definition(), account: Data(), amount: 0
        )) { error in
            XCTAssertEqual(error as? ReviewedCrossChainSubmissionError, .invalidRecipient)
        }
    }
}
