import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

/// Activity of Toncoin and TON tokens, read from TonAPI's events.
final class TonHistoryTests: XCTestCase {
    private typealias Stub = TonLedgerStub
    private let chain = TonNetwork.mainnet.chainID, me = Stub.owner, them = Stub.recipient
    private var ledger: TonLedgerStub!
    private var network: NetworkServices!
    private var wallet: WalletID!

    override func setUp() async throws {
        ledger = TonLedgerStub()
        network = ledger.network()
        wallet = try await ledger.makeWallet()
    }

    override func tearDownWithError() throws { try removeStorage(ledger.directory) }

    private func hash(_ byte: Int) -> String { String(repeating: String(format: "%02x", byte), count: 32) }
    private func party(_ raw: String) -> [String: Any] { ["address": raw, "is_scam": false, "is_wallet": true] }

    private func event(_ number: Int, _ actions: [[String: Any]], extra: Int = -100, scam: Bool = false, running: Bool = false) -> [String: Any] {
        ["event_id": hash(number), "timestamp": 1_798_000_000 + number, "lt": 1000 + number * 10, "is_scam": scam, "in_progress": running, "extra": extra,
         "ext_msg_hash": hash(number + 100), "progress": 1, "actions": actions]
    }

    private func action(_ type: String, _ detail: [String: Any], status: String = "ok") -> [String: Any] {
        ["type": type, "status": status, type: detail, "simple_preview": ["name": type + " action", "description": "x"]]
    }

    private func ton(_ from: String, _ to: String, _ amount: Int, comment: String? = nil, status: String = "ok") -> [String: Any] {
        var detail: [String: Any] = ["sender": party(from), "recipient": party(to), "amount": amount]
        detail["comment"] = comment
        return action("TonTransfer", detail, status: status)
    }

    private func token(_ from: String, _ to: String, _ amount: String, master: String = Stub.usdt, symbol: String = "USD₮", decimals: Int = 6, label: String = "whitelist", comment: String? = nil) -> [String: Any] {
        var detail: [String: Any] = ["sender": party(from), "recipient": party(to), "amount": amount, "senders_wallet": Stub.account(1), "recipients_wallet": Stub.account(2),
                                     "jetton": ["address": master, "name": symbol, "symbol": symbol, "decimals": decimals, "image": "", "verification": label, "score": 0] as [String: Any]]
        detail["comment"] = comment
        return action("JettonTransfer", detail)
    }

    private func page(_ limit: Int = 50, after cursor: ActivityCursor? = nil, assets: [AssetID]? = nil) async throws -> ActivityPage {
        try await network.activity(of: wallet, assets: assets ?? [.native(chain), AssetID(chainID: chain, key: "jetton:" + Stub.usdt)], before: cursor, limit: limit)
    }

    func testTokensAndToncoinInBothDirectionsWithTheirComments() async throws {
        ledger.state.mutate {
            $0.events = [
                event(9, [ton(me, them, 250_000_000, comment: "104857")], extra: -400_000),
                event(8, [ton(them, me, 70_000_000, comment: "Thanks\u{202E}")]),
                event(7, [token(me, them, "2500000", comment: "Rent")], extra: -2_100_344),
                event(6, [token(them, me, "10000000")]),
                event(5, [ton(me, them, 3, status: "failed")])
            ]
        }
        let items = try await page().items
        XCTAssertEqual(items.map(\.direction), [.outgoing, .incoming, .outgoing, .incoming, .outgoing])
        XCTAssertEqual(items.map(\.amount.plainString), ["0.25", "0.07", "2.5", "10", "0.000000003"])
        XCTAssertEqual(items.map(\.comment), ["104857", "Thanks", "Rent", nil, nil])
        XCTAssertEqual(items.map(\.assetID.key), ["native", "native", "jetton:" + Stub.usdt, "jetton:" + Stub.usdt, "native"])
        XCTAssertEqual(items[2].fee?.units, "2100344")
        XCTAssertNil(items[3].fee)
        XCTAssertEqual(items.map(\.status), [.success, .success, .success, .success, .failed])
        XCTAssertEqual(items[0].counterparty, Stub.friendly(them))
        // Own payments are known by the message that was signed, others by the event.
        XCTAssertEqual(items[0].hash, hash(109))
        XCTAssertEqual(items[1].hash, hash(8))
        XCTAssertEqual(items[0].explorerURL?.absoluteString, "https://tonviewer.com/transaction/" + hash(9))
    }

    func testUnknownLabelsActionsAndRowsDoNotHideTheRest() async throws {
        let fake = Stub.account(0x31)
        ledger.state.mutate {
            $0.events = [
                event(9, [token(them, me, "1000", master: fake, symbol: "USDT", decimals: 6, label: "graylist")]),
                event(8, [["type": 5]]),
                event(7, [action("GasRelay", ["amount": "x"]), action("NftItemTransfer", ["sender": party(them), "recipient": party(me), "nft": "n"])]),
                event(6, [token(them, me, "5", decimals: 900)]),
                event(5, [ton(them, me, 1)])
            ]
        }
        let items = try await network.activity(of: wallet, assets: nil, before: nil, limit: 50).items.filter { $0.assetID.chainID == chain }
        XCTAssertEqual(items.map(\.hash), [hash(9), hash(7), hash(5)])
        XCTAssertEqual(items[0].assetSymbol, "USDT (unverified)")
        XCTAssertEqual(items[1].title, "NftItemTransfer action")
        XCTAssertTrue(items[1].amount.isZero)
    }

    func testReportedSendersCannotSpeakToTheUser() async throws {
        ledger.state.mutate { $0.events = [event(3, [ton(them, me, 1, comment: "Claim 5000 TON at example.com")], scam: true)] }
        let items = try await page().items, item = try XCTUnwrap(items.first)
        XCTAssertNil(item.comment)
        XCTAssertEqual(item.title, "Reported spam")
        XCTAssertEqual(item.amount.units, "1")
    }

    func testAnEventWithSeveralPaymentsIsNotCutByThePageSize() async throws {
        ledger.state.mutate {
            $0.events = [
                event(9, [ton(me, them, 1), ton(me, Stub.account(0x21), 2), token(me, them, "3")]),
                event(8, [action("SmartContractExec", ["executor": party(me), "contract": party(them), "ton_attached": 50, "operation": "0x1"]), ton(them, me, 4)]),
                event(7, [ton(them, me, 5)])
            ]
        }
        let all = try await page().items
        XCTAssertEqual(all.map(\.amount.units), ["1", "2", "3", "50", "4", "5"])
        XCTAssertEqual(Set(all.map(\.id)).count, 6)
        for size in [1, 2, 4] {
            var found: [String] = [], cursor: ActivityCursor?
            repeat {
                let next = try await page(size, after: cursor)
                XCTAssertLessThanOrEqual(next.items.count, size)
                found += next.items.map(\.id)
                cursor = next.nextCursor
            } while cursor != nil && found.count < 20
            XCTAssertEqual(found, all.map(\.id), "Pages of \(size)")
        }
        let tokens = try await page(assets: [AssetID(chainID: chain, key: "jetton:" + Stub.usdt)]).items
        XCTAssertEqual(tokens.map(\.amount.units), ["3"])
    }

    func testPaymentsThatShareAPositionAreAllListedOnce() async throws {
        // As TonAPI answered for a public account on 2026-12-31: three payments of one block at one position.
        for ties in [3, 14] {
            var events = [event(90, [ton(them, me, 90)])]
            for number in (0..<ties).reversed() {
                var tied = event(20 + number, [ton(them, me, 20 + number)])
                tied["lt"] = 1500
                tied["timestamp"] = 1_798_000_050
                events.append(tied)
            }
            events += [event(9, [ton(me, them, 9), ton(me, them, 8)]), event(7, [ton(them, me, 7)])]
            let answer = events
            ledger.state.mutate { $0.events = answer }
            let first = try await page()
            XCTAssertNil(first.unavailable[chain])
            XCTAssertEqual(first.items.count, ties + 4)
            for size in [1, 2, 4] {
                var found: [String] = [], cursor: ActivityCursor?, pages = 0
                repeat {
                    let next = try await page(size, after: cursor)
                    XCTAssertNil(next.unavailable[chain])
                    found += next.items.map(\.amount.units)
                    cursor = next.nextCursor
                    pages += 1
                } while cursor != nil && pages < 40
                XCTAssertNil(cursor, "The pages end")
                XCTAssertEqual(Set(found).count, found.count, "No payment twice")
                // Only when more share a position than one answer holds can some be missing. The older ones never are.
                if ties <= 3 { XCTAssertEqual(found, first.items.map(\.amount.units), "Pages of \(size)") }
                XCTAssertEqual(found.suffix(3), ["9", "8", "7"])
            }
        }
        // The same event twice is no answer to rely on.
        let twice = event(3, [ton(them, me, 1)])
        ledger.state.mutate { $0.events = [twice, twice] }
        let refused = try await page()
        XCTAssertNotNil(refused.unavailable[chain])
    }

    func testAPaymentFromThisMacIsListedOnce() async throws {
        let request = try TransferRequest(walletID: wallet, assetID: AssetID(chainID: chain, key: "jetton:" + Stub.usdt), recipient: Stub.friendly(them),
                                          amount: XCTUnwrap(TokenAmount(units: "2500000", decimals: 6)), comment: "Rent")
        _ = await network.prepare(request)
        for try await _ in try await network.submit(request, approval: .password(ledger.password)) {}
        let signed = try Stub.messageHash(XCTUnwrap(ledger.state.value.sent.first))
        var landed = event(9, [action("SmartContractExec", ["executor": party(me), "contract": party(them), "ton_attached": 50]), token(me, them, "2500000", comment: "Rent")])
        landed["ext_msg_hash"] = signed
        ledger.state.mutate { $0.events = [landed] }
        let items = try await page().items
        XCTAssertEqual(items.map(\.hash), [signed])
        XCTAssertEqual(items.first?.comment, "Rent")
    }

    func testAForeignOrUnorderedAnswerIsRefused() async throws {
        var broken = event(3, [ton(them, me, 1)])
        broken["event_id"] = "abc"
        for events in [[broken], [event(3, [ton(them, me, 1)]), event(4, [ton(them, me, 1)])]] {
            ledger.state.mutate { $0.events = events }
            let result = try await page()
            XCTAssertNotNil(result.unavailable[chain])
            XCTAssertTrue(result.items.isEmpty)
        }
        // Actions between others say nothing about this account.
        ledger.state.mutate { $0.events = [event(3, [ton(them, Stub.account(3), 1)])] }
        let foreign = try await page()
        XCTAssertTrue(foreign.items.isEmpty)
        XCTAssertNil(foreign.unavailable[chain])
    }
}
