import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABICompatibilityReviewContractTests: XCTestCase {
    func testSmallNonemptyDynamicArrayOfEmptyTuplesRemainsDecodable() throws {
        let type: ABI.Element.ParameterType = .array(type: .tuple(types: []), length: 0)
        let data = ABIContractVectors.word(32) + ABIContractVectors.word(2)
        let decoded = ABIDecoder.decodeSignleType(type: type, data: data)
        let values = try XCTUnwrap(decoded.value as? [[AnyObject]])
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values.allSatisfy { $0.isEmpty })
        XCTAssertEqual(decoded.bytesConsumed, 32)
    }

    func testSmallFixedArrayOfEmptyTuplesConsumesNoPayloadBytes() throws {
        let type: ABI.Element.ParameterType = .array(type: .tuple(types: []), length: 2)
        let decoded = ABIDecoder.decodeSignleType(type: type, data: Data())
        let values = try XCTUnwrap(decoded.value as? [[AnyObject]])
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values.allSatisfy { $0.isEmpty })
        XCTAssertEqual(decoded.bytesConsumed, 0)
    }

    func testIndexedOneWordTupleRemainsAnOpaqueHashForBothEventKinds() throws {
        let hash = Data(repeating: 0xA1, count: 32)
        for anonymous in [false, true] {
            let event = ABI.Element.Event(name: "TupleHash", inputs: [
                .init(name: "hash", type: .tuple(types: [.uint(bits: 256)]), indexed: true)
            ], anonymous: anonymous)
            let topics = anonymous ? [hash] : [event.topic, hash]
            let decoded = try XCTUnwrap(
                event
                    .decodeReturnedLogs(eventLogTopics: topics, eventLogData: Data())
            )
            XCTAssertEqual(decoded["hash"] as? Data, hash)
            XCTAssertEqual(decoded["0"] as? Data, hash)
        }
    }

    func testFunctionEncoderWritesTheCanonicalLeftAlignedTwentyFourBytes() throws {
        let function = Data((1 ... 24).map(UInt8.init))
        let encoded = try XCTUnwrap(
            ABIEncoder
                .encodeSingleType(type: .function, value: function as AnyObject)
        )
        XCTAssertEqual(encoded, function + Data(repeating: 0, count: 8))
        let decoded = ABIDecoder.decodeSignleType(type: .function, data: encoded)
        XCTAssertEqual(decoded.value as? Data, function)
        XCTAssertEqual(decoded.bytesConsumed, 32)
    }

    func testFunctionEncoderRejectsValuesWithoutExactlyTwentyFourBytes() {
        for length in [0, 23, 25, 32] {
            XCTAssertNil(ABIEncoder.encodeSingleType(
                type: .function, value: Data(repeating: 0xAB, count: length) as AnyObject
            ))
        }
    }
}
