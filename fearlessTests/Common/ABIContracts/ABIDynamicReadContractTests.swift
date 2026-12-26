import Foundation
import XCTest
@testable import fearless

final class ABIDynamicReadContractTests: XCTestCase {
    func testUnicodeStringLengthCountsUtf8Bytes() {
        let text = "Fearless 🌏 日本"
        let data = ABIContractVectors.word(32) + ABIContractVectors.stringBody(text)
        let result = ABIDecoder.decodeSignleType(type: .string, data: data)
        XCTAssertEqual(result.value as? String, text)
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testEmptyStringHasAValidOffsetAndZeroLengthBody() {
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(0)
        XCTAssertEqual(ABIDecoder.decodeSignleType(type: .string, data: data).value as? String, "")
    }

    func testInvalidUtf8DoesNotBecomeALossilyDecodedString() {
        let data = ABIContractVectors.word(32) + ABIContractVectors.body(Data([0xFF]))
        XCTAssertNil(ABIDecoder.decodeSignleType(type: .string, data: data).value)
    }

    func testDynamicBytesKeepNullsAndHighBytesWithoutStringConversion() {
        let payload = Data([0, 0xFF, 0x80, 0, 1])
        let data = ABIContractVectors.word(32) + ABIContractVectors.body(payload)
        XCTAssertEqual(ABIDecoder.decodeSignleType(type: .dynamicBytes, data: data).value as? Data, payload)
    }

    func testDeclaredDynamicLengthCannotExceedTheAvailableBody() {
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(33) + Data(repeating: 0, count: 32)
        for type: ABI.Element.ParameterType in [.string, .dynamicBytes] {
            let result = ABIDecoder.decodeSignleType(type: type, data: data)
            XCTAssertNil(result.value)
            XCTAssertNil(result.bytesConsumed)
        }
    }

    func testLegacyBytes32TokenMetadataCompatibilityIsPreserved() {
        let bytes = Data(repeating: 0x61, count: 32)
        XCTAssertEqual(
            ABIDecoder.decodeSignleType(type: .string, data: bytes).value as? String,
            String(repeating: "a", count: 32)
        )
        XCTAssertEqual(ABIDecoder.decodeSignleType(type: .dynamicBytes, data: bytes).value as? Data, bytes)
    }

    func testTwoDynamicHeadsResolveTheirOwnRelativeOffsets() throws {
        let data = ABIContractVectors.word(64) + ABIContractVectors.word(128)
            + ABIContractVectors.stringBody("alpha") + ABIContractVectors.body(Data([1, 2, 3]))
        let types: [ABI.Element.ParameterType] = [.string, .dynamicBytes]
        let values = try XCTUnwrap(ABIDecoder.decode(types: types, data: data))
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values[0] as? String, "alpha")
        XCTAssertEqual(values[1] as? Data, Data([1, 2, 3]))
    }

    func testOffsetWithoutALengthWordFails() {
        let data = ABIContractVectors.word(32) + Data([0])
        XCTAssertNil(ABIDecoder.decodeSignleType(type: .dynamicBytes, data: data).value)
    }
}
