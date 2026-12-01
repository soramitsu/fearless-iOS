import Foundation
import XCTest
@testable import fearless

final class TypedDataTypeTests: XCTestCase {
    func testNestedDependenciesAreSortedByNameAndNotFieldOrder() throws {
        let types: MessageTypes = [
            "Transfer": [.init(name: "owner", type: "Person"), .init(name: "asset", type: "Asset")],
            "Person": [.init(name: "wallet", type: "address")],
            "Asset": [.init(name: "value", type: "uint256")]
        ]
        XCTAssertEqual(
            try encodedType(primaryType: "Transfer", types: types),
            "Transfer(Person owner,Asset asset)Asset(uint256 value)Person(address wallet)"
        )
    }

    func testSharedDependencyIsEncodedOnce() throws {
        let types: MessageTypes = [
            "Mail": [.init(name: "from", type: "Person"), .init(name: "to", type: "Person")],
            "Person": [.init(name: "wallet", type: "address")]
        ]
        XCTAssertEqual(
            try encodedType(primaryType: "Mail", types: types),
            "Mail(Person from,Person to)Person(address wallet)"
        )
    }

    func testNestedArrayDependenciesRetainTheUnderlyingStruct() throws {
        let types: MessageTypes = [
            "Batch": [.init(name: "people", type: "Person[][2]")],
            "Person": [.init(name: "wallet", type: "address")]
        ]
        XCTAssertEqual(
            try encodedType(primaryType: "Batch", types: types),
            "Batch(Person[][2] people)Person(address wallet)"
        )
    }

    func testRecursiveTypeDeclarationTerminatesWithoutDuplicateDefinition() throws {
        let types: MessageTypes = ["Node": [.init(name: "next", type: "Node")]]
        XCTAssertEqual(try encodedType(primaryType: "Node", types: types), "Node(Node next)")
    }

    func testUnusedTypeCannotChangeEncodedType() throws {
        let types: MessageTypes = [
            "Input": [.init(name: "value", type: "uint8")],
            "Unused": [.init(name: "secret", type: "bytes32")]
        ]
        XCTAssertEqual(try encodedType(primaryType: "Input", types: types), "Input(uint8 value)")
    }

    func testMissingPrimaryTypeIsRejected() {
        XCTAssertThrowsError(try encodedType(primaryType: "Absent", types: [:]))
    }
}
