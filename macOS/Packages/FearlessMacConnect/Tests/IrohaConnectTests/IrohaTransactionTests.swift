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
        guard case let .swap(swap) = tx.operation else { return XCTFail("Expected a swap") }
        XCTAssertEqual(swap.amountIn, vector.amountIn)
        XCTAssertTrue(swap.inputIsBase)
        XCTAssertEqual(swap.minimumOut, vector.minimumOut)
        XCTAssertEqual(tx.account, vector.accountID)
        XCTAssertEqual(swap.contract, "irohac1qyqqqqqqqqqqqqputuv64zhf0a0a4hhlqdj2lhnwuzq4xjq3qexfh")
        XCTAssertEqual(tx.feeLimits.count, 1)
        XCTAssertEqual(tx.feeLimits.first?.component, "Pipeline gas")
        XCTAssertEqual(tx.feeLimits.first?.amount, "2.5")
        XCTAssertEqual(tx.feeLimits.first?.assetID, "7EAD8EFYUx1aVKZPUU1fyKvr8dF1")
        XCTAssertEqual(tx.gasLimit, 1_000_000)
        XCTAssertEqual(tx.expiry.timeIntervalSince(tx.creation), 100)
        XCTAssertEqual(try IrohaPairingSession.hash(tx.payload).map { String(format: "%02x", $0) }.joined(), vector.signingHash)
    }

    func testRustEncodedTransfersMatchBothNetworksAndRejectHiddenInstructions() throws {
        struct Vector: Decodable {
            let network, networkID, from, to, asset, amount, hash: String
            let publicKey, payload: Data
            let multiple, delegated: Data?
            let created: Double
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "asset-transfers", withExtension: "json", subdirectory: "Fixtures"))
        for vector in try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url)) {
            let network: IrohaConnectNetwork = vector.network == "minamoto" ? .minamoto : .taira
            let genesis = try IrohaConnectNetworkID.parse(vector.networkID).bytes
            func review(_ payload: Data) throws -> IrohaReviewedTransaction {
                try IrohaReviewedTransaction(payload: payload, network: network, networkID: genesis, publicKey: vector.publicKey,
                                             account: vector.from, now: Date(timeIntervalSince1970: vector.created / 1000 + 1),
                                             irohaHash: IrohaPairingSession.hash)
            }
            let tx = try review(vector.payload)
            guard case let .transfer(transfer) = tx.operation else { return XCTFail("Expected a transfer") }
            XCTAssertEqual(tx.network, network)
            XCTAssertEqual(tx.account, vector.from)
            XCTAssertEqual(transfer.recipient, vector.to)
            XCTAssertEqual(transfer.assetID, vector.asset)
            XCTAssertEqual(transfer.amount, vector.amount)
            XCTAssertNil(transfer.dataspaceID)
            XCTAssertNil(tx.gasLimit)
            XCTAssertEqual(tx.feeLimits.first?.amount, "0.2")
            XCTAssertEqual(tx.feeLimits.first?.assetID, vector.asset)
            XCTAssertEqual(try IrohaPairingSession.hash(tx.payload).map { String(format: "%02x", $0) }.joined(), vector.hash)
            var other = vector.payload
            let type = try XCTUnwrap(other.range(of: Data("iroha.transfer".utf8)))
            other[type.lowerBound] ^= 1
            XCTAssertThrowsError(try review(other))
            XCTAssertThrowsError(try review(vector.payload + vector.payload))
            if let multiple = vector.multiple { XCTAssertThrowsError(try review(multiple)) }
            if let delegated = vector.delegated { XCTAssertThrowsError(try review(delegated)) }
        }
    }

    /// What test.tonswap.org asks for: `RecordSccpMessage` from the site's own encoder.
    func testReviewsABridgeTransferToTheTonTestnetAndRefusesOtherRoutes() throws {
        struct Vector: Decodable {
            let payload, publicKey, otherRoute, masterchain, emptyAccount, shortRecipient: Data
            let accountID, networkID, recipient, amount, signingHash: String
            let routeRevision: UInt32
            let created: Double
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "bridge-transfer", withExtension: "json", subdirectory: "Fixtures"))
        let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
        func review(_ payload: Data, network: IrohaConnectNetwork = .taira) throws -> IrohaReviewedTransaction {
            try IrohaReviewedTransaction(payload: payload, network: network, networkID: IrohaConnectNetworkID.parse(vector.networkID).bytes,
                                         publicKey: vector.publicKey, account: vector.accountID,
                                         now: Date(timeIntervalSince1970: vector.created / 1000 + 1), irohaHash: IrohaPairingSession.hash)
        }
        let tx = try review(vector.payload)
        guard case let .bridge(bridge) = tx.operation else { return XCTFail("Expected a bridge transfer") }
        XCTAssertEqual(bridge.destination, .testnet)
        XCTAssertEqual(bridge.recipient, vector.recipient)
        XCTAssertEqual(bridge.amount, vector.amount)
        XCTAssertEqual(bridge.routeRevision, vector.routeRevision)
        XCTAssertEqual(tx.account, vector.accountID)
        XCTAssertEqual(tx.expiry.timeIntervalSince(tx.creation), 120)
        XCTAssertNil(tx.gasLimit)
        XCTAssertEqual(tx.feeLimits.map(\.amount), ["0.25"])
        XCTAssertEqual(tx.feeLimits.map(\.assetID), ["6TEAJqbb8oEPmLncoNiMRbLEK6tw"])
        XCTAssertEqual(try IrohaPairingSession.hash(tx.payload).map { String(format: "%02x", $0) }.joined(), vector.signingHash)

        XCTAssertThrowsError(try review(vector.otherRoute)) { XCTAssertEqual($0 as? IrohaTransactionReviewError, .unsupported) }
        for payload in [vector.masterchain, vector.emptyAccount, vector.shortRecipient] {
            XCTAssertThrowsError(try review(payload)) { XCTAssertEqual($0 as? IrohaTransactionReviewError, .invalid) }
        }
        XCTAssertThrowsError(try review(vector.payload, network: .minamoto))
        // Any changed byte of the message breaks its checksum or names something else.
        let name = try XCTUnwrap(vector.payload.range(of: Data("RecordSccpMessage".utf8)))
        for offset in [name.lowerBound, name.upperBound + 60] {
            var altered = vector.payload
            altered[offset] ^= 1
            XCTAssertThrowsError(try review(altered))
        }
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
