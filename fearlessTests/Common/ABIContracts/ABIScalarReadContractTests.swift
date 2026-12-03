import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABIScalarReadContractTests: XCTestCase {
    func testUnsignedWordRetainsAll256Bits() {
        let data = Data(repeating: 0xFF, count: 32)
        let result = ABIDecoder.decodeSignleType(type: .uint(bits: 256), data: data)
        XCTAssertEqual(result.value as? BigUInt, (BigUInt(1) << 256) - 1)
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testUnsignedWidthsDecodeTheirZeroAndMaximumWithoutTruncatingValidValues() {
        for bits: UInt64 in [8, 16, 32, 64, 128] {
            let data = Data(repeating: 0, count: 32 - Int(bits / 8)) + Data(repeating: 0xFF, count: Int(bits / 8))
            XCTAssertEqual(
                ABIDecoder.decodeSignleType(type: .uint(bits: bits), data: data).value as? BigUInt,
                (BigUInt(1) << bits) - 1
            )
            XCTAssertEqual(
                ABIDecoder.decodeSignleType(type: .uint(bits: bits), data: ABIContractVectors.word(0))
                    .value as? BigUInt,
                0
            )
        }
    }

    func testSignedWordsPreserveTwosComplementAndSignExtension() {
        for bits: UInt64 in [8, 64, 256] {
            XCTAssertEqual(
                ABIDecoder.decodeSignleType(type: .int(bits: bits), data: Data(repeating: 0xFF, count: 32))
                    .value as? BigInt,
                -1
            )
            XCTAssertEqual(
                ABIDecoder.decodeSignleType(type: .int(bits: bits), data: ABIContractVectors.word(42))
                    .value as? BigInt,
                42
            )
        }
    }

    func testAddressReadsTheRightAlignedTwentyBytes() {
        let data = Data(repeating: 0, count: 12) + Data(repeating: 0x11, count: 20)
        let result = ABIDecoder.decodeSignleType(type: .address, data: data)
        XCTAssertEqual(
            (result.value as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "11", count: 20)
        )
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testCanonicalBooleanWordsDecodeAsFalseAndTrue() {
        XCTAssertEqual(
            ABIDecoder.decodeSignleType(type: .bool, data: ABIContractVectors.word(0)).value as? Bool,
            false
        )
        XCTAssertEqual(
            ABIDecoder.decodeSignleType(type: .bool, data: ABIContractVectors.word(1)).value as? Bool,
            true
        )
    }

    func testSignatureRecoveryValuesCannotBeInterpretedAsABIBooleans() {
        for value: UInt64 in [2, 27, 28, 31, 32, 35, 36] {
            let result = ABIDecoder.decodeSignleType(type: .bool, data: ABIContractVectors.word(value))
            XCTAssertNil(result.value, "ABI booleans are restricted to zero and one: \(value)")
            XCTAssertNil(result.bytesConsumed)
        }
    }

    func testFixedBytesAreLeftAlignedAndDoNotIncludePadding() {
        for count: UInt64 in [1, 3, 24, 32] {
            let bytes = Data(repeating: 0x7A, count: Int(count))
            let result = ABIDecoder.decodeSignleType(
                type: .bytes(length: count),
                data: bytes + Data(repeating: 0, count: 32 - Int(count))
            )
            XCTAssertEqual(result.value as? Data, bytes)
            XCTAssertEqual(result.bytesConsumed, 32)
        }
    }

    func testFunctionReadsAddressAndSelectorBeforeTrailingPadding() {
        let bytes = Data(repeating: 0x11, count: 20) + Data([0xDE, 0xAD, 0xBE, 0xEF])
        let result = ABIDecoder.decodeSignleType(type: .function, data: bytes + Data(repeating: 0, count: 8))
        XCTAssertEqual(result.value as? Data, bytes)
        XCTAssertEqual(result.bytesConsumed, 32)
    }

    func testTruncatedScalarWordsFailWithoutReturningPartialValues() {
        let types: [ABI.Element.ParameterType] = [.uint(bits: 256), .int(bits: 256), .address, .bool,
                                                  .bytes(length: 32), .function]
        for type in types {
            for count in [0, 1, 31] {
                let result = ABIDecoder.decodeSignleType(type: type, data: Data(repeating: 0, count: count))
                XCTAssertNil(result.value)
                XCTAssertNil(result.bytesConsumed)
            }
        }
    }
}
