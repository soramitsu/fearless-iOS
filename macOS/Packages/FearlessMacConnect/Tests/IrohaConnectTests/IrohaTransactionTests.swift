import Foundation
import WalletCore
import XCTest
@testable import IrohaConnect

final class IrohaTransactionTests: XCTestCase {
    // The argument record, complete unsigned transaction and signing hash came from the Rust-backed JS SDK.
    private struct Fixture: Decodable {
        let payload, publicKey: Data
        let signingHash, accountID, networkID, amountIn, minimumOut: String
        let created: Double

        func review(_ bytes: Data? = nil, network: IrohaConnectNetwork = .taira,
                    key: Data? = nil, networkBytes: Data? = nil, clockOffset: Double = 1) throws -> IrohaReviewedTransaction {
            try IrohaReviewedTransaction(payload: bytes ?? payload, network: network,
                                         networkID: networkBytes ?? IrohaConnectNetworkID.parse(networkID).bytes,
                                         publicKey: key ?? publicKey, account: accountID,
                                         now: Date(timeIntervalSince1970: created / 1000 + clockOffset),
                                         irohaHash: IrohaPairingSession.hash)
        }
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "route-swap", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testReviewsExactRustEncodedCallAndFees() throws {
        let vector = try fixture()
        let tx = try vector.review()
        XCTAssertEqual(tx.amountIn, vector.amountIn)
        XCTAssertTrue(tx.inputIsBase)
        XCTAssertEqual(tx.minimumOut, vector.minimumOut)
        XCTAssertEqual(tx.account, vector.accountID)
        XCTAssertEqual(tx.contract, "irohac1qyqqqqqqqqqqqqputuv64zhf0a0a4hhlqdj2lhnwuzq4xjq3qexfh")
        XCTAssertEqual(tx.feeLimits.count, 1)
        XCTAssertEqual(tx.feeLimits.first?.component, "Pipeline gas")
        XCTAssertEqual(tx.feeLimits.first?.amount, "2.5")
        XCTAssertEqual(tx.gasLimit, 1_000_000)
        XCTAssertEqual(tx.expiry.timeIntervalSince(tx.creation), 100)
        XCTAssertEqual(try IrohaPairingSession.hash(tx.payload).map { String(format: "%02x", $0) }.joined(), vector.signingHash)
    }

    func testRejectsRawDigestWrongAuthorityNetworkAndExpiredTransaction() throws {
        let vector = try fixture()
        XCTAssertThrowsError(try vector.review(IrohaPairingSession.hash(vector.payload)))
        XCTAssertThrowsError(try vector.review(network: .minamoto))
        XCTAssertThrowsError(try vector.review(key: Data(repeating: 7, count: 32)))
        XCTAssertThrowsError(try vector.review(networkBytes: Data(repeating: 1, count: 32)))
        XCTAssertThrowsError(try vector.review(clockOffset: 100))
        XCTAssertThrowsError(try vector.review(clockOffset: -31))
    }

    func testRejectsUnreviewableProgramArgumentsAndTrailingBytes() throws {
        let vector = try fixture()
        for needle in ["route_swap", "irohac1qyqqqq", "NRT0"] {
            var altered = vector.payload
            let range = try XCTUnwrap(altered.range(of: Data(needle.utf8)))
            altered[range.lowerBound] ^= 1
            XCTAssertThrowsError(try vector.review(altered))
        }
        for prefix in [Data([0xc9, 0x92, 0x6f, 0x6b]), Data([0xa8, 0xd7, 0xd2, 0x1f])] {
            var altered = vector.payload
            let range = try XCTUnwrap(altered.range(of: prefix))
            altered[range.lowerBound] ^= 2
            XCTAssertThrowsError(try vector.review(altered))
        }
        XCTAssertThrowsError(try vector.review(vector.payload + Data([0])))
        XCTAssertThrowsError(try vector.review(Data(vector.payload.dropLast())))
    }
}
