import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABICompositeReadContractTests: XCTestCase {
    func testStaticArrayReadsBothInlineWords() {
        let type: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: 2)
        let result = ABIDecoder.decodeSignleType(
            type: type,
            data: ABIContractVectors.word(7) + ABIContractVectors.word(9)
        )
        XCTAssertEqual(result.value as? [BigUInt], [7, 9])
        XCTAssertEqual(result.bytesConsumed, 64)
    }

    func testDynamicArrayReadsLengthAndAllInlineElements() {
        let type: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(3) + ABIContractVectors.word(1)
            + ABIContractVectors.word(2) + ABIContractVectors.word(3)
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        XCTAssertEqual(result.value as? [BigUInt], [1, 2, 3])
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testEmptyDynamicArrayIsDifferentFromInvalidData() {
        let type: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: 0)
        let result = ABIDecoder.decodeSignleType(
            type: type,
            data: ABIContractVectors.word(32) + ABIContractVectors.word(0)
        )
        XCTAssertEqual(result.value as? [BigUInt], [])
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testFixedStringArrayOffsetsStartAtItsTupleHead() {
        let type: ABI.Element.ParameterType = .array(type: .string, length: 2)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(64) + ABIContractVectors.word(128)
            + ABIContractVectors.stringBody("first") + ABIContractVectors.stringBody("second")
        XCTAssertEqual(ABIDecoder.decodeSignleType(type: type, data: data).value as? [String], ["first", "second"])
    }

    func testDynamicStringArrayOffsetsStartAfterTheLengthWord() {
        let type: ABI.Element.ParameterType = .array(type: .string, length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(2) + ABIContractVectors.word(64)
            + ABIContractVectors.word(128) + ABIContractVectors.stringBody("first") + ABIContractVectors
            .stringBody("second")
        XCTAssertEqual(ABIDecoder.decodeSignleType(type: type, data: data).value as? [String], ["first", "second"])
    }

    func testNestedStaticArraysUseTheFullInnerArrayWidth() {
        let type: ABI.Element.ParameterType = .array(type: .array(type: .uint(bits: 256), length: 2), length: 2)
        let data = ABIContractVectors.word(1) + ABIContractVectors.word(2) + ABIContractVectors
            .word(3) + ABIContractVectors.word(4)
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        XCTAssertEqual(result.value as? [[BigUInt]], [[1, 2], [3, 4]])
        XCTAssertEqual(result.bytesConsumed, 128)
    }

    func testInvalidStaticElementDoesNotReturnAPartialDynamicArray() {
        let type: ABI.Element.ParameterType = .array(type: .bool, length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(2) + ABIContractVectors
            .word(1) + ABIContractVectors.word(2)
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        XCTAssertNil(result.value)
        XCTAssertNil(result.bytesConsumed)
    }

    func testInvalidDynamicElementDoesNotReturnAPartialDynamicArray() {
        let type: ABI.Element.ParameterType = .array(type: .string, length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(2) + ABIContractVectors.word(64)
            + ABIContractVectors.word(128) + ABIContractVectors.stringBody("first") + ABIContractVectors
            .body(Data([0xFF]))
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        XCTAssertNil(result.value)
        XCTAssertNil(result.bytesConsumed)
    }

    func testDynamicArrayInTheSecondPositionConsumesOnlyItsOwnHeadWord() throws {
        let types: [ABI.Element.ParameterType] = [.uint(bits: 256), .array(type: .string, length: 0),
                                                  .uint(bits: 256)]
        let data = ABIContractVectors.word(7) + ABIContractVectors.word(96) + ABIContractVectors.word(9)
            + ABIContractVectors.word(1) + ABIContractVectors.word(32) + ABIContractVectors.stringBody("hello")
        let values = try XCTUnwrap(ABIDecoder.decode(types: types, data: data))
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values[0] as? BigUInt, 7)
        XCTAssertEqual(values[1] as? [String], ["hello"])
        XCTAssertEqual(values[2] as? BigUInt, 9)
    }

    func testStaticTuplePreservesEachDistinctTypeAndItsCombinedWidth() throws {
        let type: ABI.Element.ParameterType = .tuple(types: [.uint(bits: 256), .bool, .bytes(length: 2)])
        let data = ABIContractVectors.word(7) + ABIContractVectors
            .word(1) + Data([0xAA, 0xBB]) + Data(repeating: 0, count: 30)
        let result = ABIDecoder.decodeSignleType(type: type, data: data)
        let values = try XCTUnwrap(result.value as? [AnyObject])
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values[0] as? BigUInt, 7)
        XCTAssertEqual(values[1] as? Bool, true)
        XCTAssertEqual(values[2] as? Data, Data([0xAA, 0xBB]))
        XCTAssertEqual(result.bytesConsumed, 96)
    }

    func testDynamicTupleInTheSecondPositionPreservesTheFollowingParameter() throws {
        let types: [ABI.Element.ParameterType] = [.uint(bits: 256), .tuple(types: [.string]), .uint(bits: 256)]
        let data = ABIContractVectors.word(7) + ABIContractVectors.word(96) + ABIContractVectors.word(9)
            + ABIContractVectors.word(32) + ABIContractVectors.stringBody("hello")
        let values = try XCTUnwrap(ABIDecoder.decode(types: types, data: data))
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values[1] as? [String], ["hello"])
        XCTAssertEqual(values[2] as? BigUInt, 9)
    }
}
