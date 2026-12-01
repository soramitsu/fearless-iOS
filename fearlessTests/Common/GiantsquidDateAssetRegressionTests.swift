import Foundation
import XCTest
import SoraFoundation
@testable import fearless

final class GiantsquidDateAssetRegressionTests: XCTestCase {
    private let wireTimestamp = "2023-11-14T22:13:20.000000Z"
    private let epoch: Int64 = 1_700_000_000

    func testJapaneseCalendarRequestUsesGregorianWireDate() throws {
        let locale = Locale(identifier: "ja_JP@calendar=japanese")
        XCTAssertEqual(locale.calendar.identifier, .japanese)
        try assertWireFormatter(locale: locale)
    }

    func testBuddhistCalendarRequestUsesGregorianWireDate() throws {
        let locale = Locale(identifier: "th_TH@calendar=buddhist")
        XCTAssertEqual(locale.calendar.identifier, .buddhist)
        try assertWireFormatter(locale: locale)
    }

    func testArabicCalendarRequestUsesAsciiGregorianWireDate() throws {
        let locale = Locale(identifier: "ar_SA@calendar=islamic")
        XCTAssertEqual(locale.calendar.identifier, .islamic)
        try assertWireFormatter(locale: locale)
    }

    func testExplicitWireOffsetsResolveToTheSameEpoch() throws {
        let formatter = DateFormatter.giantsquidDate.value(for: Locale(identifier: "ja_JP@calendar=japanese"))
        let utc = try XCTUnwrap(formatter.date(from: wireTimestamp))
        let tokyo = try XCTUnwrap(formatter.date(from: "2023-11-15T07:13:20.000000+0900"))
        let western = try XCTUnwrap(formatter.date(from: "2023-11-14T14:13:20.000000-0800"))
        XCTAssertEqual(utc.timeIntervalSince1970, TimeInterval(epoch), accuracy: 0.000_001)
        XCTAssertEqual(tokyo, utc)
        XCTAssertEqual(western, utc)
    }

    func testArrowTimestampRendersFixedUtcWireDateAndRoundTrips() throws {
        let element: ArrowsquidHistoryElement = try decode([
            "id": "arrow-wire", "timestamp": epoch, "address": "owner", "success": true
        ])
        XCTAssertEqual(element.timestampInSeconds, epoch)
        XCTAssertEqual(element.itemTimestamp, epoch)
        XCTAssertEqual(element.timestamp, "2023-11-14T22:13:20.000000+0000")
        let formatter = DateFormatter.giantsquidDate.value(for: Locale(identifier: "th_TH@calendar=buddhist"))
        let parsed = try XCTUnwrap(formatter.date(from: element.timestamp))
        XCTAssertEqual(parsed.timeIntervalSince1970, TimeInterval(epoch), accuracy: 0.000_001)
    }

    func testDecodedTransferRetainsWireEpochAssetAndFeeAsset() throws {
        let fixture = try SquidHistoryFixture(.giantsquid, utility: false)
        let transfer: GiantsquidTransfer = try decode([
            "id": "giant-transfer", "amount": "12345", "timestamp": wireTimestamp,
            "from": ["id": fixture.owner], "to": ["id": fixture.peer],
            "success": true, "feeAmount": "25", "signedData": ["fee": ["partialFee": "50"]]
        ])
        XCTAssertEqual(transfer.timestampInSeconds, epoch)
        let transaction = assertMapping(transfer, fixture: fixture, identifier: "giant-transfer")
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "123.45"))
        XCTAssertEqual(transaction.type, TransactionType.outgoing.rawValue)
        XCTAssertEqual(transaction.peerName, fixture.peer)
        XCTAssertEqual(transaction.fees.map(\.assetId), [fixture.asset.id, fixture.asset.id])
        XCTAssertEqual(transaction.fees.map(\.amount.decimalValue), [Decimal(25) / 100, Decimal(5) / 10])
        let noFee: GiantsquidTransfer = try decode([
            "id": "giant-no-fee", "amount": "1", "timestamp": wireTimestamp,
            "from": ["id": fixture.owner], "to": ["id": fixture.peer], "success": true
        ])
        let noFeeTransaction = assertMapping(noFee, fixture: fixture, identifier: "giant-no-fee")
        XCTAssertTrue(noFeeTransaction.fees.isEmpty)
    }

    func testDecodedRewardRetainsWireEpochAssetAndEra() throws {
        let fixture = try SquidHistoryFixture(.giantsquid, utility: false)
        let reward: GiantsquidReward = try decode([
            "id": "giant-reward", "amount": "250", "timestamp": wireTimestamp,
            "accountId": fixture.owner, "validator": fixture.peer, "era": 19
        ])
        XCTAssertEqual(reward.timestampInSeconds, epoch)
        let transaction = assertMapping(reward, fixture: fixture, identifier: "giant-reward")
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "2.5"))
        XCTAssertEqual(transaction.type, TransactionType.reward.rawValue)
        XCTAssertEqual(transaction.details, "#19")
        XCTAssertEqual(transaction.peerFirstName, fixture.peer)
    }

    func testDecodedBondAndSlashRetainWireEpochAndSelectedAsset() throws {
        let fixture = try SquidHistoryFixture(.giantsquid, utility: false)
        let bond: GiantsquidBond = try decode([
            "id": "giant-bond", "amount": "450", "timestamp": wireTimestamp,
            "accountId": fixture.owner, "blockNumber": 21
        ])
        let slash: GiantsquidSlash = try decode([
            "id": "giant-slash", "amount": "125", "timestamp": wireTimestamp,
            "accountId": fixture.owner, "blockNumber": 22, "era": 19
        ])
        XCTAssertEqual(bond.timestampInSeconds, epoch)
        XCTAssertEqual(slash.timestampInSeconds, epoch)
        let bondTransaction = assertMapping(bond, fixture: fixture, identifier: "giant-bond")
        let slashTransaction = assertMapping(slash, fixture: fixture, identifier: "giant-slash")
        XCTAssertEqual(bondTransaction.amount.decimalValue, Decimal(string: "4.5"))
        XCTAssertEqual(slashTransaction.amount.decimalValue, Decimal(string: "1.25"))
        XCTAssertEqual(bondTransaction.details, "#21")
        XCTAssertEqual(slashTransaction.details, "#22")
    }

    func testDecodedExtrinsicRetainsWireEpochAssetAndFee() throws {
        let fixture = try SquidHistoryFixture(.giantsquid, utility: false)
        let extrinsic: GiantsquidExtrinsic = try decode([
            "id": "giant-extrinsic", "hash": "extrinsic-hash", "timestamp": wireTimestamp,
            "section": "staking", "method": "bond", "status": "success",
            "signedData": ["fee": ["partialFee": "25"]]
        ])
        XCTAssertEqual(extrinsic.timestampInSeconds, epoch)
        let transaction = assertMapping(extrinsic, fixture: fixture, identifier: "extrinsic-hash")
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "0.25"))
        XCTAssertEqual(transaction.type, TransactionType.extrinsic.rawValue)
        XCTAssertEqual(transaction.status, .commited)
        XCTAssertEqual(transaction.fees.map(\.assetId), [fixture.asset.id])
        XCTAssertEqual(transaction.peerFirstName, "staking")
        XCTAssertEqual(transaction.peerLastName, "bond")
    }

    private func assertWireFormatter(locale: Locale) throws {
        let formatter = DateFormatter.giantsquidDate.value(for: locale)
        XCTAssertEqual(formatter.locale.identifier, "en_US_POSIX")
        XCTAssertEqual(formatter.calendar.identifier, .gregorian)
        let parsed = try XCTUnwrap(formatter.date(from: wireTimestamp))
        XCTAssertEqual(formatter.timeZone.secondsFromGMT(for: parsed), 0)
        XCTAssertEqual(parsed.timeIntervalSince1970, TimeInterval(epoch), accuracy: 0.000_001)
        XCTAssertEqual(formatter.string(from: parsed), "2023-11-14T22:13:20.000000+0000")
    }

    private func decode<Model: Decodable>(_ object: [String: Any]) throws -> Model {
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(Model.self, from: data)
    }

    private func assertMapping(
        _ model: WalletRemoteHistoryItemProtocol,
        fixture: SquidHistoryFixture,
        identifier: String
    ) -> AssetTransactionData {
        XCTAssertEqual(model.itemTimestamp, epoch)
        let transaction = model.createTransactionForAddress(
            fixture.owner, chain: fixture.chain, asset: fixture.asset
        )
        XCTAssertEqual(transaction.timestamp, epoch)
        XCTAssertEqual(transaction.assetId, fixture.asset.id)
        XCTAssertEqual(transaction.assetId, "7")
        XCTAssertEqual(transaction.transactionId, identifier)
        return transaction
    }
}
