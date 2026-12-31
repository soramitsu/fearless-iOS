import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class TonBalanceNativeTests: TonBalanceTestCase {
    func testTestnetUsesItsV4R2ContractWithoutRequestingFiatRates() async throws {
        let fixture = try fixture(chainId: TonChainSelection.testnetChainId)
        let publicKey = Data(repeating: 0x66, count: 32)
        let account = ChainAccountModel(
            chainId: TonChainSelection.mainnetChainId, accountId: publicKey, publicKey: publicKey,
            cryptoType: CryptoType.ed25519.rawValue, ethereumBased: false
        )
        let wallet = fixture.wallet.replacingChainAccounts([account])
        let hash = try TonAddressCodec.v4R2AccountHash(publicKey: publicKey)
        let address = "0:" + hash.map { String(format: "%02x", $0) }.joined()
        try fixture.http.set("account", json: TonBalanceModels.accountJSON(address: address))
        let info = try await fixture.subject.fetchAccountInfo(for: fixture.asset(), wallet: wallet)
        XCTAssertEqual(info?.data.sendAvailable, 100)
        XCTAssertEqual(fixture.http.requests.map { $0.url?.path }, ["/v2/accounts/" + address])
        let prices = await fixture.injector.native
        XCTAssertTrue(prices.isEmpty)
    }

    func testNativeFetchDecodesHTTPInjectsSelectedCurrencyAndPersistsTheAccountKey() async throws {
        let fixture = try fixture()
        let info = try await fixture.native()
        XCTAssertEqual(info?.data.sendAvailable, 100)
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        let deliveries = await fixture.injector.native
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(deliveries.first?.0, "ton:mainnet")
        XCTAssertEqual(deliveries.first?.1.first?.currencyId, "usd")
        XCTAssertEqual(deliveries.first?.1.first?.price, "2.5")
        XCTAssertEqual(deliveries.first?.1.first?.fiatDayChange, Decimal(string: "-1.5"))
        let requests = fixture.http.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.contains { $0.url?.path == "/v2/accounts/" + TonBalanceModels.rawAccount })
        let rateURL = try XCTUnwrap(requests.first { $0.url?.path == "/v2/rates" }?.url)
        let query = URLComponents(url: rateURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(query.contains { $0.name == "tokens" && $0.value == "TON" })
        XCTAssertTrue(query.contains { $0.name == "currencies" && $0.value == "USD" })
    }

    func testNativeZeroIsPersistedAsAuthoritativeZero() async throws {
        let fixture = try fixture()
        try fixture.http.set("account", json: TonBalanceModels.accountJSON(balance: 0))
        let info = try await fixture.native()
        XCTAssertEqual(info?.data.sendAvailable, 0)
        try await assertCached(0, id: "TON", native: true, fixture: fixture)
    }

    func testMissingTonRateDoesNotDiscardAnAuthoritativeBalanceOrInventAPrice() async throws {
        let fixture = try fixture()
        try fixture.http.set("rates", json: ["rates": ["OTHER": TonBalanceModels.rates()]])
        let info = try await fixture.native()
        XCTAssertEqual(info?.data.sendAvailable, 100)
        let deliveries = await fixture.injector.native
        XCTAssertTrue(deliveries.isEmpty)
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
    }

    func testAbsentPricesDeliverAnEmptyPriceListWithoutFabricatingZero() async throws {
        let fixture = try fixture()
        try fixture.http.set("rates", json: ["rates": ["TON": [:]]])
        _ = try await fixture.native()
        let deliveries = await fixture.injector.native
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertTrue(try XCTUnwrap(deliveries.first).1.isEmpty)
    }

    func testNegativeNativeBalanceIsRejectedBeforeCachingOrInjectingPrices() async throws {
        let fixture = try fixture()
        try fixture.http.set("account", json: TonBalanceModels.accountJSON(balance: -1))
        await expectFailure { _ = try await fixture.native() }
        let rows = try await fixture.persisted()
        let deliveries = await fixture.injector.native
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(deliveries.isEmpty)
    }

    func testMalformedAccountBodyCannotEraseThePreviousBalance() async throws {
        let fixture = try fixture()
        _ = try await fixture.native()
        await fixture.operations.drain()
        try fixture.http.set("account", json: ["balance": 999])
        await expectFailure { _ = try await fixture.native() }
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        XCTAssertEqual(fixture.repository.rows.count, 1)
    }

    func testNativeTransportFailurePreservesThePreviousBalance() async throws {
        let fixture = try fixture()
        _ = try await fixture.native()
        await fixture.operations.drain()
        fixture.http.set("account", reply: .failure(.notConnectedToInternet))
        await expectFailure { _ = try await fixture.native() }
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        XCTAssertEqual(fixture.repository.rows.count, 1)
    }

    func testFailedPriceRequestKeepsTheBalanceAndDeliversNoPrice() async throws {
        for status in [429, 503] {
            let fixture = try fixture()
            try fixture.http.set("rates", json: ["error": "synthetic unavailable"], status: status)
            let info = try await fixture.native()
            XCTAssertEqual(info?.data.sendAvailable, 100)
            try await assertCached(100, id: "TON", native: true, fixture: fixture)
            let deliveries = await fixture.injector.native
            XCTAssertTrue(deliveries.isEmpty)
        }
    }

    func testEquivalentNativeFetchDoesNotWriteDuplicateCacheRows() async throws {
        let fixture = try fixture()
        _ = try await fixture.native()
        await fixture.operations.drain()
        _ = try await fixture.native()
        await fixture.operations.drain()
        XCTAssertEqual(fixture.repository.rows.count, 1)
        XCTAssertEqual(fixture.http.requests.count, 4)
    }

    func testPersistenceFailureLeavesTheSameValueRetryable() async throws {
        let fixture = try fixture()
        fixture.repository.failSaves(with: URLError(.cannotWriteToFile))
        _ = try await fixture.native()
        await fixture.operations.drain()
        XCTAssertTrue(fixture.repository.rows.isEmpty)
        fixture.repository.failSaves(with: nil)
        _ = try await fixture.native()
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        XCTAssertEqual(fixture.repository.rows.count, 1)
    }

    func testValidForeignAccountResponseCannotBeCreditedToTheRequestedWallet() async throws {
        let fixture = try fixture()
        try fixture.http.set("account", json: TonBalanceModels.accountJSON(address: TonBalanceModels.otherWallet))
        await expectFailure { _ = try await fixture.native() }
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty, "The response account identity must match the requested account before caching")
    }

    func testCancellationStopsTheHeldHTTPReadWithoutCachingAPartialBalance() async throws {
        let fixture = try fixture()
        let started = expectation(description: "Native HTTP request started")
        let stopped = expectation(description: "Cancelled native HTTP request stopped")
        fixture.http.set("account", reply: .held(started, stopped))
        let task = Task { try await fixture.native() }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        await expectFailure { _ = try await task.value }
        await fulfillment(of: [stopped], timeout: 3)
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty)
    }
}
