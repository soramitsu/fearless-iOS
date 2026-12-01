import Foundation
import XCTest
@testable import fearless

final class TypedDataDomainBoundaryTests: XCTestCase {
    func testFullWidthChainAndSaltSurviveCodableRoundTrip() throws {
        let chain = "340282366920938463463374607431768211456"
        let salt = "0x" + String(repeating: "ab", count: 32)
        let data = try JSONSerialization.data(withJSONObject: ["chainId": chain, "salt": salt])
        let domain = try JSONDecoder().decode(TypedMessageDomain.self, from: data)
        XCTAssertNil(domain.chainId)
        XCTAssertEqual(domain.encoded()["chainId"] as? String, chain)
        XCTAssertEqual(domain.salt, salt)
        let restored = try JSONDecoder().decode(TypedMessageDomain.self, from: JSONEncoder().encode(domain))
        XCTAssertEqual(restored.encoded()["chainId"] as? String, chain)
        XCTAssertEqual(restored.salt, salt)
    }

    func testHexChainInputNormalizesWithoutLosingItsNumericValue() throws {
        let domain = try decodeDomain(["chainId": "0xffffffffffffffff"])
        XCTAssertNil(domain.chainId)
        XCTAssertEqual(domain.encoded()["chainId"] as? String, "18446744073709551615")
        XCTAssertEqual(try decodeDomain(["chainId": "0x2a"]).chainId, 42)
    }

    func testNegativeMalformedAndTooWideDomainChainsAreRejected() {
        let invalid: [Any] = [-1, "-1", "abc", "0x" + String(repeating: "f", count: 65), true]
        for value in invalid {
            XCTAssertThrowsError(try decodeDomain(["chainId": value]))
        }
    }

    func testExplicitNumericDomainInitializerRetainsExistingEncoding() throws {
        let domain = TypedMessageDomain(name: "Fixture", version: "1", chainId: 42, verifyingContract: nil)
        XCTAssertEqual(domain.chainId, 42)
        XCTAssertEqual(domain.encoded()["chainId"] as? Int, 42)
        XCTAssertNil(domain.salt)
        XCTAssertEqual(
            try JSONDecoder().decode(TypedMessageDomain.self, from: JSONEncoder().encode(domain)).chainId,
            42
        )
    }

    func testEmptyArrayCannotHideUnknownOrInvalidElementTypes() {
        let encoder = TypedDataFieldEncoder(types: [:], version: .v4)
        XCTAssertThrowsError(try encoder.encode(type: "Unknown[]", value: [] as NSArray))
        XCTAssertThrowsError(try encoder.encode(type: "uint7[]", value: [] as NSArray))
        XCTAssertThrowsError(try encoder.encode(type: "uint8[-1][]", value: [] as NSArray))
        XCTAssertNoThrow(try encoder.encode(type: "uint8[][]", value: [] as NSArray))
    }

    private func decodeDomain(_ object: [String: Any]) throws -> TypedMessageDomain {
        try JSONDecoder().decode(TypedMessageDomain.self, from: JSONSerialization.data(withJSONObject: object))
    }
}
