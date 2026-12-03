import BigInt
import Foundation
import XCTest
@testable import fearless

final class TypedDataABIEncodingBoundaryTests: XCTestCase {
    func testBoxedUnsignedMaximumRetainsAll64Bits() throws {
        let encoded = try XCTUnwrap(ABIEncoder.encodeSingleType(
            type: .uint(bits: 64),
            value: NSNumber(value: UInt64.max)
        ))
        XCTAssertEqual(encoded, Data(repeating: 0, count: 24) + Data(repeating: 255, count: 8))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .int(bits: 64), value: NSNumber(value: UInt64.max)))
    }

    func testBoxedSignedMinimumUsesSignExtensionAndCannotBecomeUnsigned() throws {
        let value = NSNumber(value: Int64.min)
        let encoded = try XCTUnwrap(ABIEncoder.encodeSingleType(type: .int(bits: 64), value: value))
        XCTAssertEqual(encoded, Data(repeating: 255, count: 24) + Data([128]) + Data(repeating: 0, count: 7))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .uint(bits: 256), value: value))
    }

    func testSmallBoxedIntegerBoundsAreExact() {
        let values: [(AnyObject, Data)] = [
            (NSNumber(value: Int8.min), Data(repeating: 255, count: 31) + Data([128])),
            (NSNumber(value: Int8.max), Data(repeating: 0, count: 31) + Data([127]))
        ]
        for (value, expected) in values {
            XCTAssertEqual(ABIEncoder.encodeSingleType(type: .int(bits: 8), value: value), expected)
        }
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .int(bits: 8), value: NSNumber(value: -129)))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: NSNumber(value: -1)))
        XCTAssertEqual(
            ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: NSNumber(value: UInt8.max)),
            Data(repeating: 0, count: 31) + Data([255])
        )
    }

    func testTypedBigIntegerInputsRespectDeclaredSignednessAndWidth() {
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: BigInt(-1) as AnyObject))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .int(bits: 8), value: BigUInt(128) as AnyObject))
        XCTAssertEqual(
            ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: BigUInt(255) as AnyObject),
            Data(repeating: 0, count: 31) + Data([255])
        )
    }

    func testDirectInvalidIntegerAndByteWidthsCannotBypassParser() {
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .uint(bits: 7), value: NSNumber(value: 1)))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .int(bits: 0), value: NSNumber(value: 1)))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .int(bits: 264), value: NSNumber(value: 1)))
        XCTAssertNil(ABIEncoder.encodeSingleType(
            type: .bytes(length: 33),
            value: Data(repeating: 1, count: 33) as AnyObject
        ))
    }

    func testRawAddressRequiresExactlyTwentyBytes() {
        let address = Data(repeating: 17, count: 20)
        XCTAssertEqual(
            ABIEncoder.encodeSingleType(type: .address, value: address as AnyObject),
            Data(repeating: 0, count: 12) + address
        )
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .address, value: Data(repeating: 17, count: 19) as AnyObject))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .address, value: Data(repeating: 17, count: 21) as AnyObject))
    }

    func testFixedByteEncodingRetainsExactWidthAndRightPadding() {
        let value = Data([1, 2, 3, 4])
        XCTAssertEqual(
            ABIEncoder.encodeSingleType(type: .bytes(length: 4), value: value as AnyObject),
            value + Data(repeating: 0, count: 28)
        )
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .bytes(length: 4), value: Data([1, 2, 3]) as AnyObject))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .bytes(length: 4), value: Data([1, 2, 3, 4, 5]) as AnyObject))
    }

    func testInvalidDynamicArrayElementCannotReturnTruncatedEncoding() {
        let type = ABI.Element.ParameterType.array(type: .uint(bits: 8), length: 0)
        XCTAssertNil(ABIEncoder.encodeSingleType(type: type, value: [1, 256, 2] as AnyObject))
        let expected = word(2) + word(1) + word(255)
        XCTAssertEqual(ABIEncoder.encodeSingleType(type: type, value: [1, 255] as AnyObject), expected)
    }

    func testInvalidFixedArrayElementCannotReturnTruncatedEncoding() {
        let type = ABI.Element.ParameterType.array(type: .uint(bits: 8), length: 3)
        XCTAssertNil(ABIEncoder.encodeSingleType(type: type, value: [1, 256, 2] as AnyObject))
        XCTAssertEqual(
            ABIEncoder.encodeSingleType(type: type, value: [1, 255, 2] as AnyObject),
            word(1) + word(255) + word(2)
        )
    }

    func testTupleArityMustMatchBeforeIndexingOrDroppingFields() {
        let type = ABI.Element.ParameterType.tuple(types: [.uint(bits: 8), .uint(bits: 8)])
        XCTAssertNil(ABIEncoder.encodeSingleType(type: type, value: [1] as AnyObject))
        XCTAssertNil(ABIEncoder.encodeSingleType(type: type, value: [1, 2, 3] as AnyObject))
        XCTAssertEqual(ABIEncoder.encodeSingleType(type: type, value: [1, 2] as AnyObject), word(1) + word(2))
    }

    func testNumericHexStringsRequireAnExplicitPrefix() {
        XCTAssertNil(ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: "ff" as NSString))
        XCTAssertEqual(ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: "0xff" as NSString), word(255))
        XCTAssertEqual(ABIEncoder.encodeSingleType(type: .uint(bits: 8), value: "255" as NSString), word(255))
    }

    func testIntegerByteArraysRejectOverflowInsteadOfTruncating() {
        XCTAssertEqual(ABIEncoder.convertToData([0, 255] as AnyObject, type: .bytes(length: 2)), Data([0, 255]))
        XCTAssertNil(ABIEncoder.convertToData([0, 256] as AnyObject, type: .bytes(length: 2)))
        XCTAssertNil(ABIEncoder.convertToData([-1] as AnyObject, type: .bytes(length: 1)))
    }

    private func word(_ value: UInt8) -> Data {
        Data(repeating: 0, count: 31) + Data([value])
    }
}
