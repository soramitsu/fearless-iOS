import BigInt
import Foundation
import XCTest
@testable import fearless

final class ABIEventReadContractTests: XCTestCase {
    func testTransferLogMapsIndexedAddressesAndDataToNamesAndOriginalPositions() throws {
        let value = try XCTUnwrap(transfer().decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.transferTopic, ABIContractVectors.addressWord(0x11),
                             ABIContractVectors.addressWord(0x22)],
            eventLogData: ABIContractVectors.word(123)
        ))
        XCTAssertEqual(value["name"] as? String, "Transfer")
        for key in ["0", "from"] {
            XCTAssertEqual(
                (value[key] as? fearless.Address)?.address.lowercased(),
                "0x" + String(repeating: "11", count: 20)
            )
        }
        for key in ["1", "to"] {
            XCTAssertEqual(
                (value[key] as? fearless.Address)?.address.lowercased(),
                "0x" + String(repeating: "22", count: 20)
            )
        }
        XCTAssertEqual(value["2"] as? BigUInt, 123)
        XCTAssertEqual(value["value"] as? BigUInt, 123)
    }

    func testWrongNonAnonymousEventSignatureIsRejected() {
        XCTAssertNil(transfer().decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.word(9), ABIContractVectors.addressWord(0x11),
                             ABIContractVectors.addressWord(0x22)],
            eventLogData: ABIContractVectors.word(123)
        ))
    }

    func testMissingOrExtraIndexedTopicsCannotProduceAPartialEvent() {
        let valid = [ABIContractVectors.transferTopic, ABIContractVectors.addressWord(0x11),
                     ABIContractVectors.addressWord(0x22)]
        for topics in [Array(valid.dropLast()), valid + [ABIContractVectors.word(7)]] {
            XCTAssertNil(transfer().decodeReturnedLogs(
                eventLogTopics: topics,
                eventLogData: ABIContractVectors.word(123)
            ))
        }
    }

    func testTruncatedIndexedWordRejectsTheWholeEvent() {
        XCTAssertNil(transfer().decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.transferTopic, Data(repeating: 0x11, count: 31),
                             ABIContractVectors.addressWord(0x22)],
            eventLogData: ABIContractVectors.word(123)
        ))
    }

    func testIndexedStringAndStaticArrayRemainOpaqueHashWords() throws {
        let event = ABI.Element.Event(name: "Indexed", inputs: [
            .init(name: "labelHash", type: .string, indexed: true),
            .init(name: "arrayHash", type: .array(type: .uint(bits: 256), length: 2), indexed: true)
        ], anonymous: false)
        let label = Data(repeating: 0xA1, count: 32)
        let array = Data(repeating: 0xB2, count: 32)
        let value = try XCTUnwrap(event.decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.indexedTopic, label, array], eventLogData: Data()
        ))
        XCTAssertEqual(value["0"] as? Data, label)
        XCTAssertEqual(value["labelHash"] as? Data, label)
        XCTAssertEqual(value["1"] as? Data, array)
        XCTAssertEqual(value["arrayHash"] as? Data, array)
    }

    func testInterleavedUnnamedParametersKeepTheirOriginalPositions() throws {
        let event = ABI.Element.Event(name: "Transfer", inputs: [
            .init(name: "from", type: .address, indexed: true),
            .init(name: "", type: .address, indexed: false),
            .init(name: "", type: .uint(bits: 256), indexed: true)
        ], anonymous: false)
        let value = try XCTUnwrap(event.decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.transferTopic, ABIContractVectors.addressWord(0x11),
                             ABIContractVectors.word(456)],
            eventLogData: ABIContractVectors.addressWord(0x22)
        ))
        XCTAssertEqual(
            (value["0"] as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "11", count: 20)
        )
        XCTAssertEqual(
            (value["1"] as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "22", count: 20)
        )
        XCTAssertEqual(value["2"] as? BigUInt, 456)
        XCTAssertNil(value[""])
        XCTAssertEqual(Set(value.keys), ["name", "0", "1", "2", "from"])
    }

    func testAnonymousEventStartsWithItsFirstIndexedArgumentWithoutASignatureTopic() throws {
        let value = try XCTUnwrap(transfer(anonymous: true).decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.addressWord(0x11), ABIContractVectors.addressWord(0x22)],
            eventLogData: ABIContractVectors.word(123)
        ))
        XCTAssertEqual(
            (value["from"] as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "11", count: 20)
        )
        XCTAssertEqual(
            (value["to"] as? fearless.Address)?.address.lowercased(),
            "0x" + String(repeating: "22", count: 20)
        )
        XCTAssertEqual(value["value"] as? BigUInt, 123)
    }

    func testTruncatedNonIndexedDataRejectsTheWholeEvent() {
        XCTAssertNil(transfer().decodeReturnedLogs(
            eventLogTopics: [ABIContractVectors.transferTopic, ABIContractVectors.addressWord(0x11),
                             ABIContractVectors.addressWord(0x22)],
            eventLogData: Data(repeating: 0, count: 31)
        ))
    }

    private func transfer(anonymous: Bool = false) -> ABI.Element.Event {
        ABI.Element.Event(name: "Transfer", inputs: [
            .init(name: "from", type: .address, indexed: true),
            .init(name: "to", type: .address, indexed: true),
            .init(name: "value", type: .uint(bits: 256), indexed: false)
        ], anonymous: anonymous)
    }
}
