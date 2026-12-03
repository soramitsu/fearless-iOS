import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABIPublicDecodeContractTests: XCTestCase {
    func testDocumentedBazSelectorDecodesNamedAndPositionalInputs() throws {
        // Solidity's published baz(uint32,bool) example: selector cdcd77c0, arguments69,true.
        let data = Data([0xCD, 0xCD, 0x77, 0xC0]) + ABIContractVectors.word(69) + ABIContractVectors.word(1)
        let result = try XCTUnwrap(baz().decodeInputData(data))
        XCTAssertEqual(result["0"] as? BigUInt, 69)
        XCTAssertEqual(result["x"] as? BigUInt, 69)
        XCTAssertEqual(result["1"] as? Bool, true)
        XCTAssertEqual(result["y"] as? Bool, true)
    }

    func testWrongSelectorAndTruncatedFunctionArgumentsAreRejected() {
        let body = ABIContractVectors.word(69) + ABIContractVectors.word(1)
        XCTAssertNil(baz().decodeInputData(Data([0, 0, 0, 0]) + body))
        XCTAssertNil(baz().decodeInputData(Data([0xCD, 0xCD, 0x77, 0xC0]) + ABIContractVectors.word(69)))
        XCTAssertNil(baz().decodeInputData(Data([0xCD, 0xCD, 0x77, 0xC0]) + Data(body.dropLast())))
    }

    func testConstructorArgumentsDecodeWithoutAFunctionSelector() throws {
        let element = ABI.Element.constructor(.init(inputs: [
            .init(name: "owner", type: .address), .init(name: "limit", type: .uint(bits: 256))
        ], constant: false, payable: false))
        let result = try XCTUnwrap(element.decodeInputData(
            ABIContractVectors.addressWord(0x33) + ABIContractVectors.word(99)
        ))
        XCTAssertEqual(
            (result["owner"] as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "33", count: 20)
        )
        XCTAssertEqual(result["1"] as? BigUInt, 99)
        XCTAssertEqual(result["limit"] as? BigUInt, 99)
        XCTAssertNil(element.decodeReturnData(ABIContractVectors.word(99)))
    }

    func testReturnDataResolvesDynamicFieldsWithoutLosingNamesOrFollowingValues() throws {
        let element = ABI.Element.function(.init(name: "status", inputs: [], outputs: [
            .init(name: "counter", type: .uint(bits: 256)), .init(name: "", type: .string),
            .init(name: "enabled", type: .bool)
        ], constant: true, payable: false))
        let data = ABIContractVectors.word(7) + ABIContractVectors.word(96) + ABIContractVectors.word(1)
            + ABIContractVectors.stringBody("fearless")
        let result = try XCTUnwrap(element.decodeReturnData(data))
        XCTAssertEqual(result["counter"] as? BigUInt, 7)
        XCTAssertEqual(result["1"] as? String, "fearless")
        XCTAssertEqual(result["enabled"] as? Bool, true)
        XCTAssertEqual(result["2"] as? Bool, true)
        XCTAssertNil(result[""])
    }

    func testInvalidReturnPayloadDoesNotPublishAPartialNamedResult() {
        let element = ABI.Element.function(.init(name: "status", inputs: [], outputs: [
            .init(name: "counter", type: .uint(bits: 256)), .init(name: "label", type: .string)
        ], constant: true, payable: false))
        XCTAssertNil(element.decodeReturnData(ABIContractVectors.word(7)))
        let invalid = ABIContractVectors.word(7) + ABIContractVectors.word(64)
            + ABIContractVectors.body(Data([0xFF]))
        XCTAssertNil(element.decodeReturnData(invalid))
    }

    func testLatestRoundDataSchemaRetainsFiveFieldsAndASignedNegativeAnswer() throws {
        // Same scalar output schema as ChainlinkOperationFactory, without invoking its IO or pricing conversion.
        let outputs: [ABI.Element.InOut] = [
            .init(name: "roundId", type: .uint(bits: 80)), .init(name: "answer", type: .int(bits: 256)),
            .init(name: "startedAt", type: .int(bits: 256)), .init(name: "updatedAt", type: .int(bits: 256)),
            .init(name: "answeredInRound", type: .uint(bits: 80))
        ]
        let element = ABI.Element.function(.init(
            name: "latestRoundData",
            inputs: [],
            outputs: outputs,
            constant: true,
            payable: false
        ))
        let maximumRound = Data(repeating: 0, count: 22) + Data(repeating: 0xFF, count: 10)
        let negativeAnswer = Data(repeating: 0xFF, count: 30) + Data([0xCF, 0xC7]) // -12345
        let data = maximumRound + negativeAnswer + ABIContractVectors.word(1_730_000_000)
            + ABIContractVectors.word(1_730_000_060) + ABIContractVectors.word(9)
        let result = try XCTUnwrap(element.decodeReturnData(data))
        XCTAssertEqual(result["roundId"] as? BigUInt, (BigUInt(1) << 80) - 1)
        XCTAssertEqual(result["answer"] as? BigInt, -12345)
        XCTAssertEqual(result["startedAt"] as? BigInt, 1_730_000_000)
        XCTAssertEqual(result["updatedAt"] as? BigInt, 1_730_000_060)
        XCTAssertEqual(result["answeredInRound"] as? BigUInt, 9)
        XCTAssertEqual(result["1"] as? BigInt, -12345)
    }

    private func baz() -> ABI.Element {
        .function(.init(name: "baz", inputs: [
            .init(name: "x", type: .uint(bits: 32)), .init(name: "y", type: .bool)
        ], outputs: [.init(name: "r", type: .bool)], constant: true, payable: false))
    }
}
