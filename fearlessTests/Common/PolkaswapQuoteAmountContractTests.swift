import XCTest
@testable import fearless

final class PolkaswapQuoteAmountContractTests: XCTestCase {
    func testDesiredInputUsesInputPrecisionAndMaximumOutputQuote() throws {
        let fixture = PolkaswapContractFixture()
        let result = try XCTUnwrap(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(),
            quote: [fixture.quote(amount: "10000", dex: 1), fixture.quote(amount: "30000", dex: 2)],
            swapVariant: .desiredInput
        ))
        XCTAssertEqual(result.fromAmount, 2)
        XCTAssertEqual(result.toAmount, 3)
        XCTAssertEqual(result.bestQuote.dexId, 2)
    }

    func testDesiredOutputUsesOutputPrecisionAndMinimumInputQuote() throws {
        let fixture = PolkaswapContractFixture()
        let result = try XCTUnwrap(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset,
            params: fixture.params(amount: "30000", variant: .desiredOutput),
            quote: [fixture.quote(amount: "4000", dex: 1), fixture.quote(amount: "2000", dex: 2)],
            swapVariant: .desiredOutput
        ))
        XCTAssertEqual(result.fromAmount, 3, "The entered amount is denominated in the output asset")
        XCTAssertEqual(result.toAmount, 2, "The quoted amount is denominated in the input asset")
        XCTAssertEqual(result.bestQuote.dexId, 2)
    }

    func testInvalidQuotesAreIgnoredWhileValidQuotesRemainEligible() throws {
        let fixture = PolkaswapContractFixture()
        let result = try XCTUnwrap(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(),
            quote: [fixture.quote(amount: "invalid"), fixture.quote(amount: "30000")], swapVariant: .desiredInput
        ))
        XCTAssertEqual(result.toAmount, 3)
    }

    func testEmptyAndMalformedOnlyQuotesProduceNoEstimate() {
        let fixture = PolkaswapContractFixture()
        for quotes in [[], [fixture.quote(amount: "-1")], [fixture.quote(amount: "wrong")]] {
            XCTAssertNil(fixture.factory.createAmounts(
                fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(),
                quote: quotes, swapVariant: .desiredInput
            ))
        }
    }

    func testMalformedDesiredAmountProducesNoEstimate() {
        let fixture = PolkaswapContractFixture()
        XCTAssertNil(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(amount: "invalid"),
            quote: [fixture.quote(amount: "30000")], swapVariant: .desiredInput
        ))
    }

    func testEitherMissingAssetPreventsUnitConversion() {
        let fixture = PolkaswapContractFixture()
        for (from, toAsset) in [(nil, fixture.toAsset.asset), (fixture.from.asset, nil)] {
            XCTAssertNil(fixture.factory.createAmounts(
                fromAsset: from, toAsset: toAsset, params: fixture.params(),
                quote: [fixture.quote(amount: "30000")], swapVariant: .desiredInput
            ))
        }
    }

    func testZeroDesiredAmountCannotProduceAnActionableEstimate() {
        let fixture = PolkaswapContractFixture()
        XCTAssertNil(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(amount: "0"),
            quote: [fixture.quote(amount: "30000")], swapVariant: .desiredInput
        ))
    }

    func testZeroOutputCannotProduceAnActionableEstimate() {
        let fixture = PolkaswapContractFixture()
        XCTAssertNil(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset, params: fixture.params(),
            quote: [fixture.quote(amount: "0")], swapVariant: .desiredInput
        ))
    }

    func testZeroQuoteDoesNotBeatValidDesiredOutputQuote() throws {
        let fixture = PolkaswapContractFixture()
        let result = try XCTUnwrap(fixture.factory.createAmounts(
            fromAsset: fixture.from.asset, toAsset: fixture.toAsset.asset,
            params: fixture.params(amount: "30000", variant: .desiredOutput),
            quote: [fixture.quote(amount: "0", dex: 1), fixture.quote(amount: "2000", dex: 2)],
            swapVariant: .desiredOutput
        ))
        XCTAssertEqual(result.bestQuote.dexId, 2)
    }

    func testDesiredInputDetailsUseMinimumReceiveAndBothRates() throws {
        let details = try XCTUnwrap(PolkaswapContractFixture().details())
        XCTAssertEqual(details.minMaxReceiveValue, Decimal(string: "2.985"))
        XCTAssertEqual(details.fromPerToTitle, "AAA / BBB")
        XCTAssertEqual(details.toPerFromTitle, "BBB / AAA")
        XCTAssertEqual(details.toPerFromValue, "1.500")
        XCTAssertEqual(details.route, "AAA->XOR->BBB")
    }

    func testDesiredOutputDetailsUseMaximumInputAndInverseRates() throws {
        let details = try XCTUnwrap(PolkaswapContractFixture().details(
            fromAmount: 3,
            toAmount: 2,
            variant: .desiredOutput
        ))
        XCTAssertEqual(details.minMaxReceiveValue, Decimal(string: "2.01"))
        XCTAssertEqual(details.toPerFromValue, "1.500")
    }

    func testRouteOmitsBaseAssetHopWhenItIsAnEndpoint() throws {
        let details = try XCTUnwrap(PolkaswapContractFixture().details(
            dexes: [PolkaswapDex(name: "AAA", code: 0, assetId: "aaa")]
        ))
        XCTAssertEqual(details.route, "AAA->BBB")
    }

    func testMissingDexMetadataKeepsDirectAssetRoute() throws {
        XCTAssertEqual(try XCTUnwrap(PolkaswapContractFixture().details(dexes: [])).route, "AAA->BBB")
    }

    func testZeroInputCannotRenderNonfiniteExchangeRates() {
        XCTAssertNil(PolkaswapContractFixture().details(fromAmount: 0))
    }

    func testZeroOutputCannotRenderDetails() {
        XCTAssertNil(PolkaswapContractFixture().details(toAmount: 0))
    }

    func testNegativeAmountsCannotRenderDetails() {
        let fixture = PolkaswapContractFixture()
        XCTAssertNil(fixture.details(fromAmount: -1))
        XCTAssertNil(fixture.details(toAmount: -1))
    }

    func testInvalidSlippageCannotProduceNegativeOrNaNBounds() {
        let fixture = PolkaswapContractFixture()
        for slippage: Float in [-1, 101] {
            XCTAssertNil(fixture.details(slip: slippage))
        }
    }

    func testZeroSlippageKeepsExactQuotedAmount() throws {
        let fixture = PolkaswapContractFixture()
        for variant in [SwapVariant.desiredInput, .desiredOutput] {
            XCTAssertEqual(try XCTUnwrap(fixture.details(variant: variant, slip: 0)).minMaxReceiveValue, 3)
        }
    }
}
