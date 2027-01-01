import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Activity of tokens that no catalog lists, and of payments that other programs make.
final class SolanaTokenHistoryTests: XCTestCase {
    private typealias Row = [String: Any]
    private typealias Stub = SolanaLedgerStub
    private let owner = Stub.owner, other = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw", exchange = Stub.key(77)
    private let mint = Stub.key(21), second = Stub.key(22)
    private let signature = SolanaWire.base58(Data(repeating: 9, count: 64))

    private func amount(_ units: Int, _ decimals: Int = 3) -> Row { ["amount": String(units), "decimals": decimals] }

    private func balance(_ index: Int, _ owner: String, _ units: Int, mint: String? = nil, program: String = SolanaPrograms.token2022, decimals: Int = 3) -> Row {
        ["accountIndex": index, "owner": owner, "mint": mint ?? self.mint, "programId": program, "uiTokenAmount": amount(units, decimals)]
    }

    private func body(_ keys: [String], signer: String, instructions: [Row] = [["programId": Stub.key(90)]], before: [Row], after: [Row],
                      lamports: (before: [Int], after: [Int])? = nil, error: Any = NSNull()) -> Row {
        let zeros = Array(repeating: 1000, count: keys.count)
        let accounts: [Row] = keys.map { ["pubkey": $0, "signer": $0 == signer] }
        return [
            "blockTime": 1_798_600_000,
            "transaction": ["signatures": [signature], "message": ["accountKeys": accounts, "instructions": instructions] as Row] as Row,
            "meta": ["err": error, "fee": 0, "innerInstructions": [Row](), "preBalances": lamports?.before ?? zeros, "postBalances": lamports?.after ?? zeros,
                     "preTokenBalances": before, "postTokenBalances": after] as Row
        ]
    }

    private func read(_ body: Row, viewer: String? = nil, feed: String? = nil, feeds: [String] = [], assets: Set<AssetID>? = nil, labels: [TokenRecord] = []) throws -> ActivityItem? {
        try NetworkServices.solanaHistoryRow(body, signature: signature, address: viewer ?? owner, wallet: WalletID(), chain: Catalog.chain(.solanaMainnet),
                                             tokenAccount: feed, feeds: feeds, assets: assets, labels: labels).item
    }

    private func id(_ mint: String) -> AssetID { AssetID(chainID: .solanaMainnet, key: "spl:" + mint) }

    func testAToken2022PaymentWithAFeeShowsWhatEachSideMoved() throws {
        let source = try SolanaSwapPlan.associated(owner, mint: mint, token: SolanaPrograms.token2022)
        let target = try SolanaSwapPlan.associated(other, mint: mint, token: SolanaPrograms.token2022)
        let info: Row = ["authority": owner, "source": source, "destination": target, "mint": mint, "tokenAmount": amount(1000), "feeAmount": amount(10)]
        let transfer: Row = ["programId": SolanaPrograms.token2022, "parsed": ["type": "transferCheckedWithFee", "info": info] as Row]
        let paid = body([owner, source, target], signer: owner, instructions: [transfer],
                        before: [balance(1, owner, 5000), balance(2, other, 0)], after: [balance(1, owner, 4000), balance(2, other, 990)])
        let sent = try XCTUnwrap(read(paid))
        XCTAssertEqual(sent.assetID, id(mint))
        XCTAssertEqual(sent.amount.plainString, "1")
        XCTAssertEqual(sent.direction, .outgoing)
        XCTAssertEqual(sent.counterparty, other)
        XCTAssertEqual(sent.assetSymbol, TokenLabel.short(mint))
        let received = try XCTUnwrap(read(paid, viewer: other, feed: target))
        XCTAssertEqual(received.amount.plainString, "0.99")
        XCTAssertEqual(received.direction, .incoming)
        XCTAssertEqual(received.counterparty, owner)
    }

    func testAPaymentToSeveralPeopleAtOnceIsStillVisibleToEach() throws {
        // Exchanges pay many withdrawals in one transaction through their own fee payer.
        let mine = Stub.key(31), theirs = Stub.key(32), vault = Stub.key(33)
        let batch = body([Stub.key(70), exchange, vault, mine, theirs], signer: Stub.key(70),
                         before: [balance(2, exchange, 9000), balance(3, owner, 5)],
                         after: [balance(2, exchange, 6000), balance(3, owner, 1005), balance(4, other, 2000)])
        let label = TokenRecord(key: "spl:" + mint, name: "Some token", symbol: "SOME", decimals: 3, trust: .unverified, accounts: [mine], units: "0", transferable: "0", readAt: Date())
        let item = try XCTUnwrap(read(batch, feed: mine, feeds: [owner, mine], labels: [label]))
        XCTAssertEqual(item.amount.plainString, "1")
        XCTAssertEqual(item.direction, .incoming)
        XCTAssertEqual(item.assetSymbol, "SOME")
        XCTAssertNil(item.counterparty)
        XCTAssertNil(item.fee)
        XCTAssertNil(try read(batch, feed: theirs), "An account of someone else says nothing about this wallet")
    }

    func testBalancesThatDoNotAddUpAreNotShown() throws {
        let mine = Stub.key(31), vault = Stub.key(33)
        func item(_ program: String, credit: Int) throws -> ActivityItem? {
            try read(body([exchange, vault, mine], signer: exchange,
                          before: [balance(1, exchange, 80, program: program), balance(2, owner, 0, program: program)],
                          after: [balance(1, exchange, 0, program: program), balance(2, owner, credit, program: program)]), feed: mine)
        }
        XCTAssertEqual(try item(SolanaPrograms.token, credit: 80)?.amount.units, "80")
        XCTAssertNil(try item(SolanaPrograms.token, credit: 79))
        XCTAssertEqual(try item(SolanaPrograms.token2022, credit: 79)?.amount.units, "79", "Token-2022 may withhold a fee")
        XCTAssertNil(try item(SolanaPrograms.token2022, credit: 81))
        // Newly issued tokens come from nobody.
        let minted = body([exchange, mine], signer: exchange, before: [], after: [balance(1, owner, 40)])
        XCTAssertEqual(try read(minted, feed: mine)?.direction, .incoming)
        // Malformed rows never become an amount.
        var broken = balance(1, owner, 40)
        broken["uiTokenAmount"] = ["amount": "040", "decimals": 3] as Row
        XCTAssertNil(try read(body([exchange, mine], signer: exchange, before: [], after: [broken]), feed: mine))
        XCTAssertNil(try read(body([exchange, mine], signer: exchange, before: [], after: [balance(1, owner, 40)], error: "Failed"), feed: mine))
    }

    func testAnExchangeHasNoDirection() throws {
        let mine = Stub.key(31), pool = Stub.key(33), mineToo = Stub.key(34), poolToo = Stub.key(35)
        let swap = body([owner, mine, pool, mineToo, poolToo], signer: owner,
                        before: [balance(1, owner, 500), balance(2, other, 0), balance(3, owner, 0, mint: second), balance(4, other, 90, mint: second)],
                        after: [balance(1, owner, 0), balance(2, other, 500), balance(3, owner, 90, mint: second), balance(4, other, 0, mint: second)])
        let item = try XCTUnwrap(read(swap))
        XCTAssertEqual(item.direction, .other)
        XCTAssertEqual(item.title, "Solana transaction")
        XCTAssertEqual(item.assetID, id(second), "It shows what arrived")
        XCTAssertEqual(try read(swap, assets: [id(mint)])?.amount.units, "500")
        // Bought with SOL: 2 SOL left the wallet beyond the rent of the new account.
        func buy(_ spent: Int) throws -> ActivityItem? {
            try read(body([owner, mine, pool], signer: owner, before: [balance(2, other, 700)], after: [balance(1, owner, 700), balance(2, other, 0)],
                          lamports: ([5_000_000_000, 0, 1], [5_000_000_000 - spent - 2_039_280, 2_039_280, 1])))
        }
        XCTAssertEqual(try buy(2_000_000_000)?.direction, .other)
        XCTAssertEqual(try buy(0)?.direction, .incoming, "Paying only the rent of the new account is a claim, not a purchase")
    }

    func testEveryHeldTokenIsReadAndAPageKeepsItsFeedsAfterATokenIsGone() async throws {
        let ledger = SolanaLedgerStub()
        defer { try? removeStorage(ledger.directory) }
        ledger.addMint(mint, decimals: 3, program: SolanaPrograms.token2022, extensions: [Stub.metadata(mint: mint, name: "Extended", symbol: "EXT")])
        let account = try ledger.addTokens(mint, 1000, program: SolanaPrograms.token2022)
        let signatures = (1...3).map { SolanaWire.base58(Data(repeating: UInt8($0), count: 64)) }
        let vault = Stub.key(33)
        ledger.state.mutate { state in
            state.history[account] = signatures.enumerated().map { ($0.element, 900 - $0.offset) }
            for (index, hash) in signatures.enumerated() {
                var record = self.body([self.exchange, vault, account], signer: self.exchange,
                                       before: [self.balance(1, self.exchange, 100), self.balance(2, Stub.owner, 0)],
                                       after: [self.balance(1, self.exchange, 90 - index), self.balance(2, Stub.owner, 10 + index)])
                record["transaction"] = (record["transaction"] as? Row)?.merging(["signatures": [hash]]) { _, new in new }
                state.transactions[hash] = record
            }
        }
        let network = ledger.network(), chain = try Catalog.chain(.solanaMainnet)
        let first = try await network.solanaHistory(chain, wallet: WalletID(), address: Stub.owner, assets: nil, after: nil, limit: 1)
        XCTAssertEqual(first.rows.first?.item?.amount.units, "10")
        XCTAssertEqual(first.rows.first?.item?.assetSymbol, "EXT")
        XCTAssertTrue(first.hasMore)
        // The token is sold and its account closed between two pages.
        ledger.state.mutate { $0.accounts[account] = nil }
        await network.forgetSolanaListing(of: Stub.owner)
        await ledger.store.saveTokens([], of: Stub.owner, on: .solanaMainnet)
        let next = try await network.solanaHistory(chain, wallet: WalletID(), address: Stub.owner, assets: nil, after: first.rows.last?.key, limit: 4)
        XCTAssertEqual(next.rows.compactMap(\.item?.hash), Array(signatures.dropFirst()))
        XCTAssertFalse(next.hasMore)
        // SOL alone needs no token feed.
        ledger.state.mutate { $0.calls = [] }
        _ = try await network.solanaHistory(chain, wallet: WalletID(), address: Stub.owner, assets: [.native(.solanaMainnet)], after: nil, limit: 1)
        XCTAssertEqual(ledger.calls(Stub.main, "getSignaturesForAddress"), 1)
        XCTAssertEqual(ledger.calls(Stub.main, "getTokenAccountsByOwner"), 0)
    }

    func testTheNumberOfFeedsIsBounded() async throws {
        let ledger = SolanaLedgerStub()
        defer { try? removeStorage(ledger.directory) }
        for index in 0..<40 {
            let mint = Stub.key(UInt8(100 + index))
            ledger.addMint(mint, decimals: 3)
            try ledger.addTokens(mint, 1000)
        }
        let network = ledger.network()
        let page = try await network.solanaHistory(Catalog.chain(.solanaMainnet), wallet: WalletID(), address: Stub.owner, assets: nil, after: nil, limit: 4)
        XCTAssertTrue(page.rows.isEmpty)
        XCTAssertLessThanOrEqual(ledger.calls(Stub.main, "getSignaturesForAddress"), 24)
        XCTAssertGreaterThanOrEqual(ledger.calls(Stub.main, "getSignaturesForAddress"), 13)
    }
}
