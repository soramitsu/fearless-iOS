import CryptoSwift
import Foundation
import XCTest
@testable import fearless

final class TypedDataVectorTests: XCTestCase {
    func testMailMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup1.mail)
    }

    func testEmptyDynamicMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup1.emptyDynamic)
    }

    func testUnicodeDynamicMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup1.unicodeDynamic)
    }

    func testIntegerBoundsMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup1.integerBounds)
    }

    func testAtomicMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup2.atomic)
    }

    func testNestedArraysMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup2.nestedArrays)
    }

    func testStructArraysMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup2.structArrays)
    }

    func testFixedArrayMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup2.fixedArray)
    }

    func testEmptyArrayMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup3.emptyArray)
    }

    func testSaltDomainMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup3.saltDomain)
    }

    func testWideChainMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup3.wideChain)
    }

    func testHexChainMatchesIndependentEthersVector() throws {
        try assertVector(TypedDataVectorGroup3.hexChain)
    }

    private func assertVector(_ json: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let bytes = try XCTUnwrap(json.data(using: .utf8))
        let oracle = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let input = try XCTUnwrap(oracle["input"] as? [String: Any])
        let message = try TypedMessage(json: input, version: .v4)
        let preimage = try fearless.hash(message: message, version: .v4)
        XCTAssertEqual("0x" + preimage.toHexString(), oracle["preimage"] as? String, file: file, line: line)
        XCTAssertEqual(
            "0x" + preimage.sha3(.keccak256).toHexString(),
            oracle["digest"] as? String,
            file: file,
            line: line
        )
        XCTAssertEqual(
            try encodedType(primaryType: message.primaryType, types: message.types),
            oracle["encodedType"] as? String,
            file: file,
            line: line
        )
        let encoded = try encodeData(
            primaryType: message.primaryType,
            data: message.message[0],
            types: message.types,
            version: .v4
        )
        XCTAssertEqual("0x" + encoded.toHexString(), oracle["encodedData"] as? String, file: file, line: line)
    }
}
