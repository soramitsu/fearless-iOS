import Foundation
import XCTest
@testable import fearless

/// Execute only after the negative-answer guard is installed: the unguarded
/// BigUInt conversion invokes a dependency precondition and terminates XCTest.
final class ChainlinkNegativePriceRegressionTests: XCTestCase {
    func testNegativeAnswerFailsWithoutUnsignedConversionTrap() throws {
        try expectRejected(String(repeating: "f", count: 60) + "cfc7") // -12345
    }

    func testNegativeOneFailsWithoutInventingUnsignedMaximum() throws {
        try expectRejected(String(repeating: "f", count: 64))
    }

    func testMinimumSignedAnswerFailsWithoutNegationOverflow() throws {
        try expectRejected("8" + String(repeating: "0", count: 63))
    }

    private func expectRejected(_ answer: String) throws {
        let provider = EthereumBalanceProvider()
        defer { provider.close() }
        provider.reply("eth_call", with: .success(ChainlinkPriceFixture.response(answer: answer)))
        try ChainlinkPriceFixture.expectFailure(ChainlinkPriceFixture.operation(provider: provider))
        XCTAssertEqual(provider.requests.count, 1)
    }
}
