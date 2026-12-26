import Foundation
import XCTest
@testable import fearless

final class TypedDataBoundaryTests: XCTestCase {
    func testVersionFourRejectsNonObjectPayload() {
        XCTAssertThrowsError(try TypedMessage(json: "not an object", version: .v4))
    }

    func testVersionFourRequiresPrimaryType() {
        XCTAssertThrowsError(try TypedMessage(json: ["domain": [:]], version: .v4))
    }

    func testMalformedTypePropertyCannotBeSilentlyDropped() {
        let input: [String: Any] = ["primaryType": "Input", "types": ["Input": [["type": "uint8"]]]]
        XCTAssertThrowsError(try TypedMessage(json: input, version: .v4))
    }

    func testUnsignedIntegerOverflowCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "uint8", value: 256))
    }

    func testNegativeUnsignedIntegerCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "uint256", value: -1))
    }

    func testUnsignedWidthMustBeAMultipleOfEight() {
        XCTAssertThrowsError(try preimage(type: "uint7", value: 1))
    }

    func testUnsignedWidthCannotBeZero() {
        XCTAssertThrowsError(try preimage(type: "uint0", value: 1))
    }

    func testSignedWidthMustBeAMultipleOfEight() {
        XCTAssertThrowsError(try preimage(type: "int9", value: 1))
    }

    func testIntegerWidthCannotExceed256() {
        XCTAssertThrowsError(try preimage(type: "uint264", value: 1))
    }

    func testFixedBytesRequireTheirDeclaredLength() {
        XCTAssertThrowsError(try preimage(type: "bytes4", value: "0x010203"))
    }

    func testFixedBytesCannotHaveZeroLength() {
        XCTAssertThrowsError(try preimage(type: "bytes0", value: "0x"))
    }

    func testSignedIntegerOverflowCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "int8", value: 128))
    }

    func testMissingPrimitiveCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "uint8", value: nil))
    }

    func testNullPrimitiveCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "uint8", value: NSNull()))
    }

    func testShortAddressCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "address", value: "0x1234"))
    }

    func testUnknownFieldTypeCannotBeSigned() {
        XCTAssertThrowsError(try preimage(type: "MissingStruct", value: ["value": 1]))
    }

    func testFixedArrayRejectsMissingElement() {
        XCTAssertThrowsError(try preimage(type: "uint8[3]", value: [1, 2]))
    }

    func testFixedArrayRejectsExtraElement() {
        XCTAssertThrowsError(try preimage(type: "uint8[2]", value: [1, 2, 3]))
    }

    func testNegativeArraySizeIsRejected() {
        XCTAssertThrowsError(try preimage(type: "uint8[-1]", value: [1]))
    }

    func testArrayRequiresAnArrayValue() {
        XCTAssertThrowsError(try preimage(type: "uint8[]", value: 1))
    }

    func testArrayRejectsOutOfRangeElement() {
        XCTAssertThrowsError(try preimage(type: "uint8[]", value: [1, 256]))
    }

    func testStringRejectsNumericValue() {
        XCTAssertThrowsError(try preimage(type: "string", value: 123))
    }

    func testVersionThreeRejectsArrays() {
        XCTAssertThrowsError(try preimage(type: "uint8[]", value: [1], version: .v3))
    }

    func testVersionOneRejectsMissingFieldType() throws {
        let fields: [[String: AnyObject]] = [["name": "value" as NSString, "value": 1 as NSNumber]]
        let message = try TypedMessage(json: fields, version: .v1)
        XCTAssertThrowsError(try fearless.hash(message: message, version: .v1))
    }

    private func preimage(type: String, value: Any?, version: SignTypedDataVersion = .v4) throws -> Data {
        var fields: [String: Any] = [:]
        fields["value"] = value
        let input: [String: Any] = [
            "types": [
                "EIP712Domain": [["name": "name", "type": "string"]],
                "Input": [["name": "value", "type": type]]
            ],
            "primaryType": "Input", "domain": ["name": "Fearless boundary tests"], "message": fields
        ]
        let message = try TypedMessage(json: input, version: version)
        return try fearless.hash(message: message, version: version)
    }
}
