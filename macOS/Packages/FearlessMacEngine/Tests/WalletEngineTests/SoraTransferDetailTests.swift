import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraTransferDetailTests: XCTestCase {
    private let xor = NetworkServices.soraXorAssetID
    private let txHash = "0x" + String(repeating: "ab", count: 32)

    private func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    private func decode(events: [[String: Any]]? = nil, args: [String: Any]? = nil,
                        pallet: String = "assets", method: String = "transfer", success: Int = 1,
                        account: String = "alice", legacy: Bool = false, expectedHash: String? = nil,
                        expectedBlock: Int64 = 2045) throws -> [SoraTransferLeg] {
        var detail: [String: Any] = ["block": 2045, "hash": txHash, "section": pallet, "method": method,
                                     "success": success, "signer": "alice"]
        detail["args_json"] = try args.map(json)
        detail["events_json"] = try events.map(json)
        let response = legacy ? ["type": "extrinsic", "data": detail] : detail
        let body = try JSONSerialization.data(withJSONObject: response)
        return try NetworkServices.soraTransferDetails(body, hash: expectedHash ?? txHash, block: expectedBlock,
                                                       address: account, legacySearch: legacy)
    }

    private func transferEvents(to: String, amount: String) -> [[String: Any]] {
        [["s": "balances", "m": "Transfer", "d": ["from": "alice", "to": to, "amount": amount]],
         ["s": "assets", "m": "Transfer", "d": ["alice", to, ["code": xor], amount] as [Any]]]
    }

    func testBatchUsesExactEventAmountsAndChargesFeeOnceIncludingSelfTransfer() throws {
        let fee: [String: Any] = ["s": "transactionPayment", "m": "TransactionFeePaid",
                                  "d": ["who": "alice", "actualFee": "100,018,412,589,707,326", "tip": "0"]]
        let events = transferEvents(to: "bob", amount: "1,234,567,890,123,456,789")
            + transferEvents(to: "bob", amount: "1,234,567,890,123,456,789")
            + transferEvents(to: "alice", amount: "19") + [fee]
        let sent = try decode(events: events, pallet: "utility", method: "batch")
        XCTAssertEqual(sent.map(\.ordinal), [4, 2, 0])
        XCTAssertEqual(sent.map(\.amount.units), ["19", "1234567890123456789", "1234567890123456789"])
        XCTAssertEqual(sent.compactMap(\.fee?.units), ["100018412589707326"])
        XCTAssertEqual(sent.first?.to, "alice")
        let incoming = try decode(events: events, pallet: "utility", method: "batch", account: "bob")
        XCTAssertEqual(incoming.map(\.ordinal), [2, 0])
        XCTAssertTrue(incoming.allSatisfy { $0.fee == nil })
    }

    func testLegacyArchiveDecimalAndEmptyEventPayload() throws {
        let oldArgs: [String: Any] = ["assetId": xor, "from": "alice", "to": "bob", "amount": "0.020000000000000000"]
        let oldest = try decode(args: oldArgs, account: "bob", legacy: true)
        XCTAssertEqual(oldest.map(\.amount.units), ["20000000000000000"])
        let empty: [String: Any] = ["s": "Assets", "m": "Transfer", "d": NSNull()]
        var args = oldArgs
        args["amount"] = "350000000.000000000000000019"
        XCTAssertEqual(try decode(events: [empty], args: args, account: "bob", legacy: true).first?.amount.units,
                       "350000000000000000000000019")
        XCTAssertTrue(try decode(events: [empty], args: args, success: 0, legacy: true).isEmpty)
    }

    func testHistoricBalancesCallAndAssetOnlyTokenEvents() throws {
        let args: [String: Any] = ["dest": "bob", "value": "3,000,000,000,000,000,001"]
        XCTAssertEqual(try decode(args: args, pallet: "Balances", method: "transferKeepAlive").first?.amount.units,
                       "3000000000000000001")
        let asset = transferEvents(to: "bob", amount: "42")[1]
        let other: [String: Any] = ["s": "tokens", "m": "Transfer", "d":
            ["currencyId": ["code": "0x1234"], "from": "alice", "to": "bob", "amount": "200"] as [String: Any]]
        let tokens: [String: Any] = ["s": "tokens", "m": "Transfer", "d":
            ["currencyId": ["code": xor], "from": "donor", "to": "alice", "amount": "987"] as [String: Any]]
        XCTAssertEqual(try decode(events: [asset, other, tokens]).map(\.amount.units), ["987", "42"])
        XCTAssertTrue(try decode(events: [other], pallet: "swap").isEmpty)
    }

    func testArchivedBatchDecodesWrappedAccountsAndUnquotedU128WithoutRounding() throws {
        let source = Array(repeating: 1, count: 32), destination = Array(repeating: 2, count: 32)
        let sourceAddress = "cnRWbpd9ehcMGGNSfwPfu23emzGL346bXejn6hLkq3mmAGaDv"
        let targetAddress = "cnRXvAhUCQe1StoFPfgAkqSbszsEqXBBnnHcDYqa4JtZ1jtRq"
        let id = [2] + Array(repeating: 0, count: 31)
        let units = "340282366920938463463374607431768211455"
        let balancePayload = #"{"from":[\#(source)],"to":[\#(destination)],"amount":\#(units)}"#
        let assetPayload = #"[[\#(source)],[\#(destination)],{"code":\#(id)},\#(units)]"#
        let events = [["s": "Balances", "m": "Transfer", "d": balancePayload],
                      ["s": "Assets", "m": "Transfer", "d": assetPayload]]
        let legs = try decode(events: events, pallet: "Utility", method: "batch", account: targetAddress)
        XCTAssertEqual(legs.map(\.amount.units), [units])
        XCTAssertEqual(legs.first?.from, sourceAddress)
        XCTAssertEqual(legs.first?.to, targetAddress)
    }

    func testRejectsMismatchedDetailAndMalformedOrInexactAmounts() throws {
        XCTAssertThrowsError(try decode(expectedHash: "different"))
        XCTAssertThrowsError(try decode(expectedBlock: 1))
        for amount in ["", "1.0000000000000000001", "1,23", "1e24", "2.5.5", "-42"] {
            XCTAssertThrowsError(try decode(events: transferEvents(to: "bob", amount: amount)))
        }
    }
}
