import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Which tokens an account holds, who says so, and what is shown when nobody does.
final class SolanaHeldTokensTests: XCTestCase {
    private typealias Stub = SolanaLedgerStub
    private var ledger: SolanaLedgerStub!
    private let bonk = "DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263"
    private let plain = Stub.key(21), extended = Stub.key(22)

    override func setUp() { ledger = SolanaLedgerStub() }
    override func tearDownWithError() throws { try removeStorage(ledger.directory) }

    private func read(_ network: NetworkServices) async -> HeldTokens {
        let listed = await Catalog().assets().filter { $0.chainID == .solanaMainnet && !$0.id.isNative }
        return await network.solanaHeldTokens(Stub.owner, listed: listed)
    }

    private func id(_ mint: String) -> AssetID { AssetID(chainID: .solanaMainnet, key: "spl:" + mint) }

    private func hold() throws {
        try ledger.addTokens(Stub.usdc, 2_500_000)
        ledger.addMint(bonk, decimals: 5)
        try ledger.addTokens(bonk, 123_456)
        ledger.addMint(plain, decimals: 3)
        try ledger.addName(plain, name: "Plain\u{202E} token\n", symbol: "USDC")
        try ledger.addTokens(plain, 1500)
        try ledger.addTokens(plain, 500, at: Stub.key(31), state: 2)
        ledger.addMint(extended, decimals: 9, program: SolanaPrograms.token2022,
                       extensions: [Stub.record(.metadataPointer, Data(count: 64)), Stub.metadata(mint: extended, name: "Extended", symbol: "EXT")])
        try ledger.addTokens(extended, 7_000_000_001, program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)])
    }

    func testEveryTokenOfBothProgramsAppearsWithItsAmountDecimalsAndName() async throws {
        try hold()
        let held = await read(ledger.network())
        XCTAssertNil(held.problem)
        XCTAssertEqual(held.assets.map(\.symbol), ["USDC", "USDT", "BONK", "EXT", "USDC"])
        XCTAssertEqual(held.assets.map(\.trust), [.verified, .verified, .verified, .unverified, .unverified])
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.total.plainString, "2.5")
        XCTAssertEqual(held.balances[id(bonk)]?.total.plainString, "1.23456")
        XCTAssertEqual(held.balances[id(extended)]?.total.plainString, "7.000000001")
        // Two accounts of one token, one of them frozen by the issuer.
        XCTAssertEqual(held.balances[id(plain)]?.total.plainString, "2")
        XCTAssertEqual(held.balances[id(plain)]?.transferable.plainString, "1.5")
        XCTAssertEqual(held.assets.last?.name, "Plain token", "A name must not carry direction or control characters")
        XCTAssertNil(held.assets.last?.tokenIconName)
        XCTAssertNil(held.assets.last?.priceID, "A copied symbol must not get a price")
        // A complete list without USDT says that there is none.
        XCTAssertEqual(held.balances.count, 5)
        XCTAssertTrue(held.balances.values.allSatisfy(\.isCurrent))
        XCTAssertEqual(held.balances[AssetID(chainID: .solanaMainnet, key: "spl:Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB")]?.total.isZero, true)
    }

    func testATokenWithoutANameIsShownByItsAddress() async throws {
        ledger.addMint(plain, decimals: 0, supply: 5000)
        try ledger.addTokens(plain, 1)
        // A single indivisible piece is a collectible and has no amount to show.
        ledger.addMint(extended, decimals: 0, supply: 1)
        try ledger.addTokens(extended, 1)
        let held = await read(ledger.network())
        let asset = try XCTUnwrap(held.assets.last)
        XCTAssertEqual(held.assets.count, 3)
        XCTAssertEqual(asset.id, id(plain))
        XCTAssertEqual(asset.name, "Unknown token")
        XCTAssertEqual(asset.symbol, plain.prefix(4) + "…" + plain.suffix(4))
    }

    func testOtherServicesListTheAccountsWhenTheFirstNodeIsDown() async throws {
        try hold()
        ledger.state.mutate {
            $0.faults[Stub.main] = .down
            $0.faults[Stub.public2 + " getTokenAccountsByOwner"] = .status(403, headers: [:])
        }
        let network = ledger.network()
        let held = await read(network)
        XCTAssertNil(held.problem)
        XCTAssertEqual(held.balances[id(extended)]?.total.plainString, "7.000000001")
        XCTAssertEqual(held.balances.count, 5)
        XCTAssertEqual(ledger.calls(Stub.molt, "getTokenAccountsByOwner"), 2)
        XCTAssertEqual(ledger.calls(Stub.jupiter, "holdings"), 0)
        // It only names accounts. Owner, mint and amount come from a proven node.
        XCTAssertEqual(Set(ledger.state.value.calls.filter { $0.host == Stub.molt }.map(\.method)), ["getTokenAccountsByOwner"])
        XCTAssertGreaterThan(ledger.calls(Stub.public2, "getMultipleAccounts"), 0)
        // The next refresh reads the amounts again but does not ask for the list.
        try ledger.addTokens(Stub.usdc, 9_000_000)
        let again = await read(network)
        XCTAssertEqual(again.balances[id(Stub.usdc)]?.total.plainString, "9")
        XCTAssertEqual(ledger.calls(Stub.molt, "getTokenAccountsByOwner"), 2)
    }

    func testAServiceThatRefusesIsAskedLastAndRetryAfterIsRespected() async throws {
        try hold()
        ledger.state.mutate {
            $0.faults[Stub.main + " getTokenAccountsByOwner"] = .error(-32010, "excluded from account secondary indexes")
            $0.faults[Stub.public2 + " getTokenAccountsByOwner"] = .status(403, headers: [:])
            $0.faults[Stub.molt] = .status(429, headers: ["Retry-After": "300"])
        }
        let network = ledger.network()
        let held = await read(network)
        XCTAssertEqual(held.balances[id(plain)]?.total.plainString, "2")
        XCTAssertNotNil(held.problem, "Jupiter is known to leave accounts out")
        func listed() -> [Int] {
            [Stub.main, Stub.public2, Stub.molt].map { ledger.calls($0, "getTokenAccountsByOwner") } + [ledger.calls(Stub.jupiter, "holdings")]
        }
        let first = listed()
        XCTAssertEqual(first.last, 1)
        await network.forgetSolanaListing(of: Stub.owner)
        ledger.clock.mutate { $0 += 120 }
        ledger.state.mutate { $0.faults[Stub.molt] = nil }
        _ = await read(network)
        XCTAssertEqual(listed(), [first[0], first[1], first[2], 2], "The others refused and must wait")
        await network.forgetSolanaListing(of: Stub.owner)
        ledger.clock.mutate { $0 += 200 }
        let complete = await read(network)
        XCTAssertNil(complete.problem)
        XCTAssertEqual(ledger.calls(Stub.molt, "getTokenAccountsByOwner"), first[2] + 2, "It is asked again after the time it named")
        await network.forgetSolanaListing(of: Stub.owner)
        ledger.clock.mutate { $0 += 3600 }
        ledger.state.mutate { $0.faults = [:] }
        _ = await read(network)
        XCTAssertEqual(ledger.calls(Stub.main, "getTokenAccountsByOwner"), first[0] + 2, "A refusal is never forever")
    }

    func testRetryAfterReadsSecondsAndDates() {
        let now = Date(timeIntervalSince1970: 1_798_700_000)
        XCTAssertEqual(NetworkServices.retryDelay("12", now: now), 12)
        XCTAssertEqual(NetworkServices.retryDelay("-4", now: now), 0)
        XCTAssertEqual(NetworkServices.retryDelay("999999999", now: now), 86400)
        XCTAssertEqual(NetworkServices.retryDelay("Thu, 31 Dec 2026 07:13:50 GMT", now: now) ?? -1, 1_798_701_230 - 1_798_700_000, accuracy: 0.5)
        XCTAssertNil(NetworkServices.retryDelay("soon", now: now))
        XCTAssertNil(NetworkServices.retryDelay(nil, now: now))
    }

    func testAListThatNamesASomeoneElsesAccountIsRefused() async throws {
        try hold()
        let foreign = try ledger.addTokens(Stub.usdc, 77, owner: Stub.key(40))
        ledger.state.mutate { $0.lists[Stub.main] = [(foreign, SolanaPrograms.token)] }
        let held = await read(ledger.network())
        // The next service gives the true list.
        XCTAssertNil(held.problem)
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.total.plainString, "2.5")
        ledger.state.mutate {
            for host in [Stub.public2, Stub.molt, Stub.jupiter] { $0.lists[host] = [(foreign, SolanaPrograms.token)] }
        }
        let fooled = await read(ledger.network())
        XCTAssertNotNil(fooled.problem)
        XCTAssertEqual(fooled.balances[id(Stub.usdc)]?.total.plainString, "2.5", "The associated account is still read directly")
        XCTAssertFalse(fooled.balances.values.contains { $0.total.units == "77" })
    }

    func testWhenNobodyListsTheLastAmountsStayAndNothingBecomesZero() async throws {
        try hold()
        let first = await read(ledger.network())
        XCTAssertNil(first.problem)
        ledger.refuseEveryListing()
        // The associated accounts of two tokens were emptied or closed meanwhile.
        try ledger.addTokens(Stub.usdc, 0)
        let bonkAccount = try SolanaSwapPlan.associated(Stub.owner, mint: bonk, token: SolanaPrograms.token)
        try ledger.addTokens(extended, 8_000_000_000, program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)])
        ledger.state.mutate { $0.accounts[bonkAccount] = nil }
        ledger.clock.mutate { $0 += 60 }
        // A new client: the amounts come from the file, as after a restart.
        let held = await read(ledger.network())
        XCTAssertNotNil(held.problem)
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.total.plainString, "2.5")
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.isCurrent, false)
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.updatedAt, Date(timeIntervalSince1970: 1_798_700_000))
        XCTAssertEqual(held.balances[id(bonk)]?.total.plainString, "1.23456")
        XCTAssertEqual(held.balances[id(bonk)]?.isCurrent, false)
        // A nonzero amount read straight from the account is current.
        XCTAssertEqual(held.balances[id(extended)]?.total.plainString, "8")
        XCTAssertEqual(held.balances[id(extended)]?.isCurrent, true)
        // Never held and nobody can tell: no amount at all, and certainly not zero.
        XCTAssertNil(held.balances[AssetID(chainID: .solanaMainnet, key: "spl:Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB")])
        XCTAssertFalse(held.balances.values.contains { $0.total.isZero })
        // Even with every host down the last amounts stay.
        ledger.state.mutate { for host in [Stub.main, Stub.public2, Stub.molt] { $0.faults[host] = .down } }
        let offline = await read(ledger.network())
        XCTAssertEqual(offline.balances.count, 4)
        XCTAssertTrue(offline.balances.values.allSatisfy { !$0.isCurrent && !$0.total.isZero })
        // When a list arrives again the emptied accounts are gone for good.
        ledger.state.mutate { $0.faults = [:] }
        let recovered = await read(ledger.network())
        XCTAssertNil(recovered.problem)
        XCTAssertEqual(recovered.balances[id(Stub.usdc)]?.total.isZero, true)
        XCTAssertNil(recovered.balances[id(bonk)])
        XCTAssertFalse(recovered.assets.contains { $0.id == id(bonk) })
    }

    func testATokenThatAnIncompleteListOmitsIsReadDirectlyBeforeItChanges() async throws {
        try hold()
        _ = await read(ledger.network())
        let usdc = try SolanaSwapPlan.associated(Stub.owner, mint: Stub.usdc, token: SolanaPrograms.token)
        ledger.refuseEveryListing()
        ledger.state.mutate {
            $0.faults[Stub.jupiter] = nil
            $0.lists[Stub.jupiter] = [(usdc, SolanaPrograms.token)]
        }
        let held = await read(ledger.network())
        XCTAssertEqual(held.balances[id(extended)]?.total.plainString, "7.000000001")
        XCTAssertEqual(held.balances[id(plain)]?.total.plainString, "2")
        XCTAssertTrue(held.balances.values.allSatisfy(\.isCurrent))
        XCTAssertNil(held.balances[AssetID(chainID: .solanaMainnet, key: "spl:Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB")])
        // An empty answer from it is no answer.
        ledger.state.mutate { $0.lists[Stub.jupiter] = [] }
        let empty = await read(ledger.network())
        XCTAssertNotNil(empty.problem)
        XCTAssertEqual(empty.balances[id(plain)]?.total.plainString, "2")
    }

    func testAPinnedNodeIsTheOnlyOneAsked() async throws {
        try hold()
        let network = ledger.network()
        let nodes = await network.nodes(for: .solanaMainnet)
        await network.selectNode(try XCTUnwrap(nodes.last), for: .solanaMainnet)
        ledger.state.mutate { $0.faults[Stub.public2 + " getTokenAccountsByOwner"] = .status(403, headers: [:]) }
        let held = await read(network)
        XCTAssertNotNil(held.problem)
        XCTAssertEqual(held.balances[id(Stub.usdc)]?.total.plainString, "2.5")
        XCTAssertEqual(Set(ledger.state.value.calls.map(\.host)), [Stub.public2])
    }

    func testOverlappingRefreshesShareOneListing() async throws {
        try hold()
        let network = ledger.network()
        async let one = read(network), two = read(network), three = read(network)
        let results = await [one, two, three]
        XCTAssertTrue(results.allSatisfy { $0.balances.count == 5 })
        XCTAssertEqual(ledger.calls(Stub.main, "getTokenAccountsByOwner"), 2)
    }

    func testScaledAndInterestBearingAmountsAreShownAsTheProgramShowsThem() async throws {
        func double(_ value: Double) -> Data { withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) } }
        func number(_ value: Int64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func short(_ value: Int16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let now: Int64 = 1_798_700_000, year: Int64 = 31_556_736
        ledger.addMint(plain, decimals: 2, program: SolanaPrograms.token2022, extensions: [
            Stub.record(.scaledUiAmountConfig, Data(count: 32) + double(1) + number(now - 5) + double(1.5))
        ])
        try ledger.addTokens(plain, 1000, program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)])
        ledger.addMint(extended, decimals: 2, program: SolanaPrograms.token2022, extensions: [
            Stub.record(.interestBearingConfig, Data(count: 32) + number(now - 2 * year) + short(0) + number(now - year) + short(500))
        ])
        try ledger.addTokens(extended, 100_000, program: SolanaPrograms.token2022, extensions: [Stub.record(.immutableOwner)])
        let held = await read(ledger.network())
        XCTAssertEqual(held.balances[id(plain)]?.total.plainString, "15")
        // One year at 5%, compounded continuously: 1000 × e^0.05.
        XCTAssertEqual(held.balances[id(extended)]?.total.plainString, "1051.27")
    }

    func testTheRecordsOfADeletedWalletAreForgotten() async throws {
        try hold()
        try await ledger.store.initialize(password: "Solana-Fixture-Only-2026")
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        let wallet = try await ledger.store.addWallet(name: "Published vector", source: .mnemonic(words: words, options: .standard))
        let network = ledger.network()
        let held = await network.heldTokens(of: wallet.id, on: .solanaMainnet)
        XCTAssertEqual(held.balances.count, 5)
        let file = ledger.directory.appendingPathComponent("tokens.json")
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains(Stub.owner))
        try await ledger.store.deleteWallet(wallet.id)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains(Stub.owner))
        let records = await ledger.store.tokenRecords(of: Stub.owner, on: .solanaMainnet)
        XCTAssertTrue(records.isEmpty)
        try await ledger.store.eraseAllData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let unsupported = await network.heldTokens(of: wallet.id, on: .soraMainnet)
        XCTAssertEqual(unsupported.problem, .unsupportedChain)
    }
}
