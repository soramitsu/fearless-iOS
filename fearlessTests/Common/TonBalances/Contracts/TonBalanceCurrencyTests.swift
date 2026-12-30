import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class TonBalanceCurrencyTests: TonBalanceTestCase {
    func testRequestedEuroQuoteIsMappedWithoutChangingTheAccountBalance() async throws {
        let fixture = try fixture(currency: .euro())
        try fixture.http.set(
            "rates",
            json: ["rates": ["TON": TonBalanceModels.rates(prices: ["EUR": 3.25], changes: ["EUR": "4.5%"])]]
        )
        let result = try await fixture.native()
        XCTAssertEqual(result?.data.sendAvailable, 100)
        let injected = await fixture.injector.native
        XCTAssertEqual(injected.first?.1.first?.currencyId, "eur")
        XCTAssertEqual(injected.first?.1.first?.price, "3.25")
        XCTAssertEqual(injected.first?.1.first?.fiatDayChange, Decimal(string: "4.5"))
        let url = try XCTUnwrap(fixture.http.requests.first { $0.url?.path == "/v2/rates" }?.url)
        XCTAssertTrue(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name == "currencies" && $0.value == "EUR"
        } == true)
    }

    func testNativePriceInAnotherCurrencyIsNotRelabelledAsTheSelectedCurrency() async throws {
        let fixture = try fixture(currency: .euro())
        _ = try await fixture.native()
        let injected = await fixture.injector.native
        XCTAssertTrue(
            try XCTUnwrap(injected.first).1.isEmpty,
            "The response contains only USD; it cannot become an EUR quote"
        )
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
    }

    func testJettonPriceInAnotherCurrencyIsNotPublishedAsTheSelectedCurrency() async throws {
        let fixture = try fixture(currency: .euro())
        let result = try await fixture.jetton()
        XCTAssertEqual(result?.data.sendAvailable, 42)
        let injected = await fixture.injector.jettons
        let jetton = try XCTUnwrap(injected.first?.1.first)
        XCTAssertTrue(jetton.priceData.isEmpty, "USD jetton rates cannot be relabelled EUR")
    }

    func testDayChangeFromAnotherCurrencyIsNotAttachedToTheSelectedQuote() async throws {
        let fixture = try fixture()
        try fixture.http.set(
            "rates",
            json: ["rates": ["TON": TonBalanceModels.rates(prices: ["USD": 2.5], changes: ["EUR": "99%"])]]
        )
        _ = try await fixture.native()
        let injected = await fixture.injector.native
        XCTAssertEqual(injected.first?.1.first?.price, "2.5")
        XCTAssertEqual(
            injected.first?.1.first?.fiatDayChange,
            0,
            "Absent USD day change must use the existing missing-change default, not EUR change"
        )
    }
}
