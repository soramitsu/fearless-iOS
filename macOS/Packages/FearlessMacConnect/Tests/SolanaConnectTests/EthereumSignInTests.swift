import FearlessWalletConnect
import Foundation
import XCTest
@testable import SolanaConnect

final class EthereumSignInTests: XCTestCase {
    private let address = "0x9d8A62f656a8d1615C1294fd71e9CFb3E4855A4F"
    private let now = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01T00:00:00Z

    private func message(_ authority: String = "example.org", statement: String? = nil) -> String {
        let description = statement.map { $0 + "\n" } ?? ""
        return "\(authority) wants you to sign in with your Ethereum account:\n\(address)\n\n\(description)\nURI: https://example.org/login\nVersion: 1\nChain ID: 1\nNonce: abcd1234\nIssued At: 2024-12-31T23:59:00.123Z"
    }

    private func validate(_ text: String, origin: String = "https://example.org", status: VerifyContext.Validation = .valid) throws {
        let context = VerifyContext(origin: origin, validation: status, verifyUrl: "")
        try EthereumSignIn.validate(text, context: context, address: address, chainID: "1", now: now)
    }

    func testOrdinaryMessageAndVerifiedSignIn() throws {
        try validate("Approve this message.", status: .unknown)
        try validate(message("https://EXAMPLE.ORG:443", statement: "Sign in for a preview."))
        try validate(message(statement: ""))
        try validate(message("example.org:8443"), origin: "https://example.org:8443")
        try validate(message().replacingOccurrences(of: address, with: address.lowercased()))
        try validate(message() + "\nExpiration Time: 2025-01-02T00:00:00Z\nNot Before: 2024-12-31T23:58:00Z\nRequest ID: my%20id\nResources:\n- ipfs://example\n- https://example.org/user/me")
    }

    func testOriginAccountAndChainAreBoundToTheVerifiedRequest() {
        for authority in ["example.net", "sub.example.org", "example.org:444", "http://example.org",
                          "user@example.org", "example.org/path", "example.org:", "example.org:999999999999999999999"] {
            XCTAssertThrowsError(try validate(message(authority)))
        }
        for status in [VerifyContext.Validation.unknown, .invalid, .scam] {
            XCTAssertThrowsError(try validate(message(), status: status))
        }
        let context = VerifyContext(origin: "https://example.org", validation: .valid, verifyUrl: "")
        XCTAssertThrowsError(try EthereumSignIn.validate(message(), context: context, address: String(repeating: "0", count: 42), chainID: "1"))
        XCTAssertThrowsError(try EthereumSignIn.validate(message(), context: context, address: address, chainID: "10"))
    }

    func testMalformedAndStaleSignInIsRejected() {
        let base = message()
        let invalid = [
            "Review:\n" + base,
            base.replacingOccurrences(of: "Version: 1", with: "Version: 2"),
            base.replacingOccurrences(of: "abcd1234", with: "short"),
            base.replacingOccurrences(of: "2024-12-31T23:59:00.123Z", with: "2024-12-31"),
            base.replacingOccurrences(of: "2024-12-31", with: "2024-02-31"),
            base.replacingOccurrences(of: "URI: https://example.org/login", with: "URI: relative"),
            base + "\nExpiration Time: 2025-01-01T00:00:00Z", base + "\nNot Before: 2025-01-02T00:00:00Z",
            base + "\nChain ID: 1", base + "\nResources:\n- relative", base + "\nRequest ID: %x"
        ]
        for text in invalid { XCTAssertThrowsError(try validate(text)) }
    }
}
