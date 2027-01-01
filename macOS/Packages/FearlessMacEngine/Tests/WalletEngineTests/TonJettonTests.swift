import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

/// Which TON tokens a wallet holds, and what is shown while the services do not answer.
final class TonJettonTests: XCTestCase {
    private typealias Stub = TonLedgerStub
    private let chain = TonNetwork.mainnet.chainID
    private var ledger: TonLedgerStub!
    private var network: NetworkServices!
    private var wallet: WalletID!
    private var usdt: AssetID { AssetID(chainID: chain, key: "jetton:" + Stub.usdt) }

    override func setUp() async throws {
        ledger = TonLedgerStub()
        network = ledger.network()
        wallet = try await ledger.makeWallet()
    }

    override func tearDownWithError() throws { try removeStorage(ledger.directory) }

    private func add(_ byte: UInt8, _ symbol: String, units: String = "7", decimals: Any = 9, _ label: String?) -> AssetID {
        ledger.state.mutate { $0.jettons[Stub.account(byte)] = .init(name: symbol + " token", symbol: symbol, decimals: decimals, verification: label, held: [Stub.owner: units]) }
        return AssetID(chainID: chain, key: "jetton:" + Stub.account(byte))
    }

    func testEveryLabelIsReadAndOnlyKnownOnesAreTrusted() async throws {
        let white = add(1, "WHT", "whitelist"), gray = add(2, "GRY", "graylist"), none = add(3, "NON", "none"), black = add(4, "BLK", "blacklist")
        let new = add(5, "NEW", "label-of-next-year"), missing = add(6, "MIS", nil), copy = add(7, "USD₮", units: "900", "none")
        let held = await network.heldTokens(of: wallet, on: chain)
        XCTAssertNil(held.problem)
        func trust(_ id: AssetID) -> AssetTrust? { held.assets.first { $0.id == id }?.trust }
        XCTAssertEqual([white, gray, none, black, new, missing, copy, usdt].map(trust),
                       [.verified, .unverified, .unverified, .flagged, .unverified, .unverified, .unverified, .verified])
        XCTAssertEqual(held.balances[usdt]?.total.plainString, "12.5")
        XCTAssertEqual(held.balances[gray]?.total.plainString, "0.000000007")
        XCTAssertTrue(held.balances.values.allSatisfy(\.isCurrent))
        // Verified tokens come first and reported ones last.
        XCTAssertEqual(held.assets.first?.id, usdt)
        XCTAssertEqual(held.assets.last?.id, black)
        XCTAssertEqual(held.assets.first { $0.id == usdt }?.priceID, "tether")
        XCTAssertNil(held.assets.first { $0.id == copy }?.priceID)
        // Where no warning is shown beside it, a copied symbol says so itself.
        let name = try await network.heldSymbol(copy, of: ledger.store.address(of: wallet, on: chain))
        XCTAssertEqual(name, "USD₮ (unverified)")
    }

    func testARowThatCannotBeReadHidesNoOther() async throws {
        _ = add(1, "ODD", decimals: "nine", "none")
        let good = add(2, "GOOD", "none")
        let held = await network.heldTokens(of: wallet, on: chain)
        XCTAssertEqual(held.balances[good]?.total.units, "7")
        XCTAssertEqual(held.balances[usdt]?.total.units, "12500000")
        XCTAssertNotNil(held.problem)
    }

    func testTetherIsZeroOnlyWhenACompleteListLacksIt() async throws {
        ledger.state.mutate { $0.jettons[Stub.usdt]?.held = [:]; $0.refusals["/v2/accounts/" + Stub.owner + "/jettons"] = [500] }
        let failed = await network.heldTokens(of: wallet, on: chain)
        XCTAssertNil(failed.balances[usdt])
        XCTAssertNotNil(failed.problem)
        XCTAssertTrue(failed.assets.contains { $0.id == usdt })
        let read = await network.heldTokens(of: wallet, on: chain)
        XCTAssertEqual(read.balances[usdt]?.total.isZero, true)
        XCTAssertNil(read.problem)
    }

    func testAFailedReadingKeepsTheLastAmountsAndToncoin() async throws {
        let other = add(1, "ONE", "none")
        _ = await network.heldTokens(of: wallet, on: chain)
        ledger.state.mutate { $0.refusals["/v2/accounts/" + Stub.owner + "/jettons"] = Array(repeating: 429, count: 4) }
        let held = await network.heldTokens(of: wallet, on: chain)
        XCTAssertNotNil(held.problem)
        for id in [usdt, other] { XCTAssertEqual(held.balances[id]?.isCurrent, false) }
        XCTAssertEqual(held.balances[usdt]?.total.units, "12500000")
        let native = await network.balances(of: wallet, assets: [.native(chain)])
        XCTAssertEqual(try native[.native(chain)]?.get().total.units, "2000000000")
        // A restart keeps them too.
        ledger.state.mutate { $0.tonapiIsDown = true }
        let restarted = await NetworkServices(store: ledger.store, session: ledger.session, tracking: .impatient).heldTokens(of: wallet, on: chain)
        XCTAssertEqual(restarted.balances[other]?.total.units, "7")
        XCTAssertEqual(restarted.balances[other]?.isCurrent, false)
        let down = await network.balances(of: wallet, assets: [.native(chain)])
        XCTAssertThrowsError(try down[.native(chain)]?.get())
    }

    // MARK: Limits of TonAPI

    func testARefusedReadIsRepeatedWithGrowingWaits() async throws {
        XCTAssertEqual(TonGateway.pauses, [.seconds(2), .seconds(4), .seconds(8)])
        ledger.state.mutate { $0.refusals["/v2/accounts/"] = [429, 429, 503] }
        let native = await network.balances(of: wallet, assets: [.native(chain)])
        XCTAssertEqual(try native[.native(chain)]?.get().total.units, "2000000000")
        XCTAssertEqual(ledger.count("tonapi.io/v2/accounts/" + Stub.owner), 4)
    }

    func testAReadThatBeganBeforeAPaymentLandedIsNotKept() async throws {
        let gateway = TonGateway(), ledger = ledger!, session = ledger.session
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://tonapi.io/v2/wallet/" + Stub.owner + "/seqno")))
        ledger.state.mutate { $0.refusals["/v2/wallet/"] = [429] }
        async let old = gateway.read(request, session: session, pauses: [.milliseconds(500)])
        while ledger.count("/seqno") == 0 { try await Task.sleep(for: .milliseconds(5)) }
        await gateway.forget()
        ledger.state.mutate { $0.sequence += 1 }
        for _ in 0..<2 {
            let data = try await gateway.read(request, session: session, pauses: [], maxAge: .seconds(60))
            XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: XCTUnwrap(data)), ["seqno": 5])
        }
        _ = try await old
        XCTAssertEqual(ledger.count("/seqno"), 3, "The refused read, its repetition and one new read")
    }

    func testOverlappingIdenticalReadsAreOneRequest() async throws {
        let network = ledger.network(pauses: [.seconds(1)]), wallet = wallet!, chain = chain
        ledger.state.mutate { $0.refusals["/v2/accounts/"] = [429] }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { _ = await network.balances(of: wallet, assets: [.native(chain)]) } }
        }
        XCTAssertLessThanOrEqual(ledger.count("tonapi.io/v2/accounts/" + Stub.owner), 3)
    }

    // MARK: ti.soramitsu.io

    func testTIIsUsedOnlyWhileItProvesToServeMainnet() async throws {
        func toncoin(_ info: [String: Any]?, answers: String = "mainnet") async throws -> (units: String?, ti: Int, tonapi: Int) {
            ledger = TonLedgerStub()
            network = ledger.network()
            wallet = try await ledger.makeWallet()
            // The two services disagree here, so that the amount tells who answered.
            ledger.state.mutate { $0.indexer = info; $0.indexerNetwork = answers; $0.indexerBalance = "1999" }
            let result = await network.balances(of: wallet, assets: [.native(chain)])
            return try (result[.native(chain)]?.get().total.units, ledger.count("/accounts/" + Stub.owner + "/balance"), ledger.count("tonapi.io/v2/accounts/" + Stub.owner))
        }
        let proven = try await toncoin(Stub.serviceInfo)
        XCTAssertEqual(proven.units, "1999")
        XCTAssertEqual(proven.tonapi, 0)
        // What it serves on 2026-12-31: no service-info.
        let today = try await toncoin(nil)
        XCTAssertEqual(today.units, "2000000000")
        XCTAssertEqual(today.ti, 0)
        let wrong: [(String, Any)] = [("schemaVersion", 2), ("serviceId", "other"), ("ecosystem", "eth"), ("chainId", "ton:testnet"), ("network", "testnet"),
                                      ("publicBaseUrl", "https://ti.example.com"), ("readOnly", false), ("capabilities", ["account-state"])]
        for (field, value) in wrong {
            var info = Stub.serviceInfo
            info[field] = value
            let result = try await toncoin(info)
            XCTAssertEqual(result.units, "2000000000", field)
            XCTAssertEqual(result.ti, 0, field)
        }
        // Every answer has to name mainnet again.
        let testnet = try await toncoin(Stub.serviceInfo, answers: "testnet")
        XCTAssertEqual(testnet.units, "2000000000")
        XCTAssertEqual(testnet.ti, 1)
    }

    func testAZeroFromTIIsCheckedWithTonAPI() async throws {
        ledger.state.mutate { $0.indexer = Stub.serviceInfo; $0.indexerBalance = "0" }
        let result = await network.balances(of: wallet, assets: [.native(chain)])
        XCTAssertEqual(try result[.native(chain)]?.get().total.units, "2000000000")
    }

    func testTIListsTheTokensWhileTonAPIFails() async throws {
        let other = add(1, "ONE", units: "70", "whitelist")
        _ = await network.heldTokens(of: wallet, on: chain)
        ledger.state.mutate {
            $0.tonapiIsDown = true
            $0.indexer = Stub.serviceInfo
            $0.indexerIsComplete = true
            $0.jettons[Stub.account(1)]?.held[Stub.owner] = "80"
        }
        let new = add(9, "NEW", units: "5", "whitelist")
        network = ledger.network()
        // The first gateway has already learned that TI does not serve mainnet, and believes it for ten minutes.
        let store = EngineStore(configuration: .init(storageDirectory: ledger.directory, keychainService: ledger.directory.lastPathComponent, urlSession: ledger.session))
        try await store.unlock(.password(ledger.password))
        var schedule = TrackingSchedule.impatient
        schedule.tonPauses = []
        let later = NetworkServices(store: store, session: ledger.session, tracking: schedule)
        let held = await later.heldTokens(of: wallet, on: chain)
        XCTAssertNil(held.problem)
        XCTAssertEqual(held.balances[other]?.total.units, "80")
        XCTAssertEqual(held.balances[other]?.isCurrent, true)
        XCTAssertEqual(held.assets.first { $0.id == other }?.symbol, "ONE")
        XCTAssertEqual(held.assets.first { $0.id == other }?.trust, .verified)
        // TI names a token but does not say whether it is known.
        XCTAssertEqual(held.assets.first { $0.id == new }?.name, "NEW token")
        XCTAssertEqual(held.assets.first { $0.id == new }?.trust, .unverified)
        // An incomplete list from TI says nothing about what it lacks.
        ledger.state.mutate { $0.indexerIsComplete = false; $0.jettons[Stub.account(1)]?.held = [:] }
        let partial = await later.heldTokens(of: wallet, on: chain)
        XCTAssertNotNil(partial.problem)
        XCTAssertEqual(partial.balances[other]?.total.units, "80")
        XCTAssertEqual(partial.balances[other]?.isCurrent, false)
        XCTAssertEqual(partial.balances[usdt]?.isCurrent, true)
    }

    func testPaymentsNeverGoThroughTI() async throws {
        ledger.state.mutate { $0.indexer = Stub.serviceInfo }
        let request = TransferRequest(walletID: wallet, assetID: .native(chain), recipient: Stub.friendly(Stub.recipient),
                                      amount: try XCTUnwrap(TokenAmount(units: "1000", decimals: 9)))
        let prepared = await network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        for try await _ in try await network.submit(request, approval: .password(ledger.password)) {}
        XCTAssertEqual(ledger.state.value.sent.count, 1)
        XCTAssertEqual(ledger.count("ti.soramitsu.io"), 0)
    }
}
