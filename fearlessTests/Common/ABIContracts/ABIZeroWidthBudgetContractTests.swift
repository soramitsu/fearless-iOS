import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABIZeroWidthBudgetContractTests: XCTestCase {
    private let emptyTuple: ABI.Element.ParameterType = .tuple(types: [])

    func testDynamicZeroWidthArrayAcceptsTheDocumentedLimitExactly() throws {
        let limit = ABIDecoder.maximumZeroWidthElements
        XCTAssertEqual(limit, 4096)
        let result = ABIDecoder.decodeSignleType(
            type: .array(type: emptyTuple, length: 0),
            data: ABIContractVectors.word(32) + ABIContractVectors.word(limit)
        )
        let values = try XCTUnwrap(result.value as? [[AnyObject]])
        XCTAssertEqual(values.count, Int(limit))
        XCTAssertTrue(values.allSatisfy { $0.isEmpty })
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testOverBudgetDynamicArrayRejectsWholeValueAndDoesNotPoisonTheNextCall() throws {
        let type: ABI.Element.ParameterType = .array(type: emptyTuple, length: 0)
        let oversized = ABIDecoder.decodeSignleType(
            type: type,
            data: ABIContractVectors.word(32) + ABIContractVectors
                .word(ABIDecoder.maximumZeroWidthElements + 1)
        )
        XCTAssertNil(oversized.value)
        XCTAssertNil(oversized.bytesConsumed)
        let valid = ABIDecoder.decodeSignleType(
            type: type, data: ABIContractVectors.word(32) + ABIContractVectors.word(2)
        )
        XCTAssertEqual(try XCTUnwrap(valid.value as? [[AnyObject]]).count, 2)
        XCTAssertEqual(valid.bytesConsumed, 32)
    }

    func testFixedZeroWidthArrayUsesTheSameExactBudgetWithoutRequiringPayloadBytes() throws {
        let limit = ABIDecoder.maximumZeroWidthElements
        let valid = ABIDecoder.decodeSignleType(type: .array(type: emptyTuple, length: limit), data: Data())
        XCTAssertEqual(try XCTUnwrap(valid.value as? [[AnyObject]]).count, Int(limit))
        XCTAssertEqual(valid.bytesConsumed, 0)
        let invalid = ABIDecoder.decodeSignleType(
            type: .array(type: emptyTuple, length: limit + 1),
            data: Data()
        )
        XCTAssertNil(invalid.value)
        XCTAssertNil(invalid.bytesConsumed)
    }

    func testNestedZeroWidthArraysShareOneBudgetIncludingOuterEntries() throws {
        let innerCount = (ABIDecoder.maximumZeroWidthElements - 2) / 2
        let inner: ABI.Element.ParameterType = .array(type: emptyTuple, length: innerCount)
        let valid = ABIDecoder.decodeSignleType(type: .array(type: inner, length: 2), data: Data())
        let outer = try XCTUnwrap(valid.value as? [[[AnyObject]]])
        XCTAssertEqual(outer.count, 2)
        XCTAssertEqual(outer.map(\.count), [Int(innerCount), Int(innerCount)])
        let largerInner: ABI.Element.ParameterType = .array(type: emptyTuple, length: innerCount + 1)
        let invalid = ABIDecoder.decodeSignleType(type: .array(type: largerInner, length: 2), data: Data())
        XCTAssertNil(invalid.value)
        XCTAssertNil(invalid.bytesConsumed)
    }

    func testSeparateDynamicHeadsShareTheWholeDecodeBudget() throws {
        let type: ABI.Element.ParameterType = .array(type: emptyTuple, length: 0)
        let half = ABIDecoder.maximumZeroWidthElements / 2
        let prefix = ABIContractVectors.word(64) + ABIContractVectors.word(96) + ABIContractVectors.word(half)
        let valid = try XCTUnwrap(
            ABIDecoder
                .decode(types: [type, type], data: prefix + ABIContractVectors.word(half))
        )
        XCTAssertEqual(valid.count, 2)
        for value in valid {
            XCTAssertEqual(try XCTUnwrap(value as? [[AnyObject]]).count, Int(half))
        }
        XCTAssertNil(ABIDecoder.decode(types: [type, type], data: prefix + ABIContractVectors.word(half + 1)))
    }

    func testZeroWidthTupleMembersAndTopLevelFieldsCannotBypassTheBudget() throws {
        let limit = Int(ABIDecoder.maximumZeroWidthElements)
        let validMembers = Array(repeating: emptyTuple, count: limit)
        let tuple = ABIDecoder.decodeSignleType(type: .tuple(types: validMembers), data: Data())
        XCTAssertEqual(try XCTUnwrap(tuple.value as? [[AnyObject]]).count, limit)
        let invalidMembers = validMembers + [emptyTuple]
        XCTAssertNil(ABIDecoder.decodeSignleType(type: .tuple(types: invalidMembers), data: Data()).value)
        XCTAssertEqual(try XCTUnwrap(ABIDecoder.decode(types: validMembers, data: Data())).count, limit)
        XCTAssertNil(ABIDecoder.decode(types: invalidMembers, data: Data()))
    }

    func testByteBackedArrayAboveTheZeroWidthLimitStillUsesItsPayloadBounds() throws {
        let count = ABIDecoder.maximumZeroWidthElements + 1
        let type: ABI.Element.ParameterType = .array(type: .uint(bits: 256), length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(count)
            + Data(repeating: 0, count: Int(count) * 32)
        let decoded = ABIDecoder.decodeSignleType(type: type, data: data)
        let values = try XCTUnwrap(decoded.value as? [BigUInt])
        XCTAssertEqual(values.count, Int(count))
        XCTAssertTrue(values.allSatisfy { $0 == 0 })
        XCTAssertEqual(decoded.bytesConsumed, 32)
    }
}
