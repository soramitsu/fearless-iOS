import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABIDecoderBoundsContractTests: XCTestCase {
    func testMissingNonAnonymousSignatureReturnsNilWithoutIndexingEmptyTopics() {
        let event = ABI.Element.Event(name: "Value", inputs: [
            .init(name: "value", type: .uint(bits: 256), indexed: false)
        ], anonymous: false)
        XCTAssertNil(event.decodeReturnedLogs(eventLogTopics: [], eventLogData: ABIContractVectors.word(7)))
    }

    func testAnonymousEventWithOnlyDataNeedsNoSignatureTopic() throws {
        let event = ABI.Element.Event(name: "Value", inputs: [
            .init(name: "value", type: .uint(bits: 256), indexed: false)
        ], anonymous: true)
        let value = try XCTUnwrap(event.decodeReturnedLogs(
            eventLogTopics: [], eventLogData: ABIContractVectors.word(7)
        ))
        XCTAssertEqual(value["value"] as? BigUInt, 7)
        XCTAssertEqual(value["0"] as? BigUInt, 7)
        XCTAssertEqual(value["name"] as? String, "Value")
    }

    func testAnonymousEventWithoutParametersHasOnlyItsName() throws {
        let event = ABI.Element.Event(name: "Ping", inputs: [], anonymous: true)
        let result = try XCTUnwrap(event.decodeReturnedLogs(eventLogTopics: [], eventLogData: Data()))
        XCTAssertEqual(result as? [String: String], ["name": "Ping"])
    }

    func testIndexedTopicMustBeExactlyOneWord() {
        let event = ABI.Element.Event(name: "Value", inputs: [
            .init(name: "value", type: .uint(bits: 256), indexed: true)
        ], anonymous: true)
        for count in [0, 31, 33, 64] {
            XCTAssertNil(event.decodeReturnedLogs(
                eventLogTopics: [Data(repeating: 0, count: count)], eventLogData: Data()
            ))
        }
        XCTAssertNotNil(event.decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.word(7)], eventLogData: Data()
        ))
    }

    func testDynamicByteLengthsLargerThanUInt64AreRejectedBeforeConversion() {
        let data = ABIContractVectors.word(32) + Data(repeating: 0xFF, count: 32)
        for type: ABI.Element.ParameterType in [.string, .dynamicBytes] {
            assertInvalid(type, data: data)
        }
    }

    func testDynamicByteLengthCannotOverflowItsLengthPrefix() {
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(UInt64.max)
        for type: ABI.Element.ParameterType in [.string, .dynamicBytes] {
            assertInvalid(type, data: data)
        }
    }

    func testDynamicArrayCountCannotOverflowConversionOrElementWidth() {
        for length in [Data(repeating: 0xFF, count: 32), ABIContractVectors.word(UInt64.max)] {
            for subtype: ABI.Element.ParameterType in [.uint(bits: 256), .string] {
                assertInvalid(.array(type: subtype, length: 0), data: ABIContractVectors.word(32) + length)
            }
        }
    }

    func testDynamicArrayCountMustFitAllElementHeadsBeforeReadingAnyTail() {
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(3) + ABIContractVectors.word(32)
        assertInvalid(.array(type: .string, length: 0), data: data)
        assertInvalid(.array(type: .uint(bits: 256), length: 0), data: data)
    }

    func testFixedArrayWidthCannotOverflowAndReadAnUnrelatedShortBuffer() {
        let type: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: UInt64.max)
        XCTAssertEqual(type.memoryUsage, UInt64.max)
        assertInvalid(type, data: ABIContractVectors.word(1))
    }

    func testNestedArrayAndTupleWidthsPreserveValidSizeAndRejectOverflow() {
        let pair: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: 2)
        XCTAssertEqual(ABI.Element.ParameterType.array(type: pair, length: 2).memoryUsage, 128)
        XCTAssertEqual(ABI.Element.ParameterType.tuple(types: [pair, .bool]).memoryUsage, 96)
        let huge: ABI.Element.ParameterType = .array(type: pair, length: UInt64.max)
        let tuple: ABI.Element.ParameterType = .tuple(types: [huge, .bool])
        XCTAssertEqual(tuple.memoryUsage, UInt64.max)
        assertInvalid(tuple, data: Data(repeating: 0, count: 64))
    }

    func testPublicPointerRejectsUnsignedOverflowAndOneByteBeyondTheBuffer() {
        for type: ABI.Element.ParameterType in [.uint(bits: 256), .string, .array(type: .bool, length: 0)] {
            for pointer in [UInt64.max, UInt64.max - 31, 33] {
                let result = ABIDecoder.decodeSignleType(
                    type: type, data: ABIContractVectors.word(1), pointer: pointer
                )
                XCTAssertNil(result.value)
                XCTAssertNil(result.bytesConsumed)
            }
        }
    }

    func testInvalidScalarWidthsAreRejectedBeforeShiftingOrSlicing() {
        let types: [ABI.Element.ParameterType] = [
            .uint(bits: 0), .uint(bits: UInt64.max), .int(bits: 257), .bytes(length: 33),
            .bytes(length: UInt64.max)
        ]
        for type in types { assertInvalid(type, data: ABIContractVectors.word(1)) }
    }

    func testEmptyZeroWidthArrayIsAllowedButNonemptyUnboundedExpansionIsRejected() throws {
        let type: ABI.Element.ParameterType = .array(type: .tuple(types: []), length: 0)
        let empty = ABIContractVectors.word(32) + ABIContractVectors.word(0)
        let decoded = try XCTUnwrap(
            ABIDecoder.decodeSignleType(type: type, data: empty)
                .value as? [AnyObject]
        )
        XCTAssertTrue(decoded.isEmpty)
        assertInvalid(type, data: ABIContractVectors.word(32) + ABIContractVectors.word(UInt64.max))
    }

    private func assertInvalid(
        _ type: ABI.Element.ParameterType,
        data: Data,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        XCTAssertNil(result.value, file: file, line: line)
        XCTAssertNil(result.bytesConsumed, file: file, line: line)
    }
}
