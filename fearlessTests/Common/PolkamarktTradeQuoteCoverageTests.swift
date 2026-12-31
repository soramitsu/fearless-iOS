import BigInt
import XCTest
@testable import fearless

final class PolkamarktTradeQuoteCoverageTests: XCTestCase {
    func testBuyQuotePreservesMarketOutcomeAndInputAmount() async throws {
        for outcome in PolkamarktOutcome.allCases {
            let transport = TradeQuoteTransport(result: buy())
            let quote = try await PolkamarktMarketDetailViewController.tradeQuote(
                isBuy: true, marketId: "7", outcome: outcome, planks: 100, rpc: client(transport)
            )
            guard case let .buy(market, selectedOutcome, collateral, minimum) = quote.mutation else {
                return XCTFail("Expected buy mutation")
            }
            XCTAssertEqual(market, "7")
            XCTAssertEqual(selectedOutcome, outcome)
            XCTAssertEqual(collateral, "100")
            XCTAssertEqual(minimum, "1222222211222222221")
            XCTAssertEqual(transport.methods, ["polkamarkt_quoteBuy"])
            XCTAssertEqual(transport.parameters.first?[1] as? String, outcome.rawValue)
            XCTAssertEqual(
                quote.summary,
                "Pay 0.0000000000000001 KUSD\nReceive about 1.234567890123456789 shares\nMarket fee: 0.01 KUSD"
            )
        }
    }

    func testSellQuotePreservesInputSharesAndUsesNetCollateralAfterFee() async throws {
        for outcome in PolkamarktOutcome.allCases {
            let transport = TradeQuoteTransport(result: sell())
            let quote = try await PolkamarktMarketDetailViewController.tradeQuote(
                isBuy: false, marketId: "7", outcome: outcome, planks: 100, rpc: client(transport)
            )
            guard case let .sell(market, selectedOutcome, shares, minimum) = quote.mutation else {
                return XCTFail("Expected sell mutation")
            }
            XCTAssertEqual(market, "7")
            XCTAssertEqual(selectedOutcome, outcome)
            XCTAssertEqual(shares, "100")
            XCTAssertEqual(minimum, "1980000000000000000")
            XCTAssertEqual(transport.methods, ["polkamarkt_quoteSell"])
            XCTAssertEqual(
                quote.summary,
                "Sell 0.0000000000000001 shares\nReceive about 2 KUSD\nMarket fee: 0.01 KUSD"
            )
        }
    }

    func testQuoteForAnotherInputAmountIsRefusedBeforeSigning() async throws {
        // A node that echoes a different input must not set what the person spends or sells.
        for isBuy in [true, false] {
            for echoed in ["1000000", "99", "0100", ""] {
                var result = isBuy ? buy() : sell()
                result[isBuy ? "collateralIn" : "sharesIn"] = echoed
                let transport = TradeQuoteTransport(result: result)
                do {
                    _ = try await PolkamarktMarketDetailViewController.tradeQuote(
                        isBuy: isBuy, marketId: "7", outcome: .yes, planks: 100, rpc: client(transport)
                    )
                    XCTFail("A quote for another amount must not become a signable mutation")
                } catch {
                    XCTAssertEqual(error as? PolkamarktSubmissionError, .quoteMismatch)
                }
                // The node is asked about the entered amount (100 planks), not the echo.
                XCTAssertEqual(String(describing: try XCTUnwrap(transport.parameters.first)[2]), "100")
            }
        }
    }

    func testMinimumOutputRoundsDownInIntegerUnits() async throws {
        for output in ["0", "1", "99", "100", "101"] {
            var result = buy()
            result["sharesOut"] = output
            let quote = try await PolkamarktMarketDetailViewController.tradeQuote(
                isBuy: true, marketId: "7", outcome: .yes, planks: 100,
                rpc: client(TradeQuoteTransport(result: result))
            )
            guard case let .buy(_, _, _, minimum) = quote.mutation else { return XCTFail("Expected buy") }
            XCTAssertEqual(minimum, (try XCTUnwrap(BigUInt(output)) * 99 / 100).description)
        }
    }

    func testNetworkErrorsEscapeQuoteBuilderWithoutMutation() async {
        for buy in [true, false] {
            let transport = TradeQuoteTransport(result: [:], error: URLError(.notConnectedToInternet))
            do {
                _ = try await PolkamarktMarketDetailViewController.tradeQuote(
                    isBuy: buy, marketId: "7", outcome: .yes, planks: 100, rpc: client(transport)
                )
                XCTFail("A failed quote must not become a signable mutation")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            }
            XCTAssertEqual(transport.methods.count, 1)
        }
    }

    func testCancellationEscapesQuoteBuilder() async {
        let transport = TradeQuoteTransport(result: [:], error: CancellationError())
        do {
            _ = try await PolkamarktMarketDetailViewController.tradeQuote(
                isBuy: true, marketId: "7", outcome: .yes, planks: 100, rpc: client(transport)
            )
            XCTFail("Cancelled quote must not return a mutation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    private func buy() -> [String: Any] {
        ["marketId": "7", "outcome": "Yes", "collateralIn": "100", "feeAmount": "10000000000000000",
         "pricingCollateral": "99", "sharesOut": "1234567890123456789"]
    }

    private func sell() -> [String: Any] {
        ["marketId": "7", "outcome": "Yes", "sharesIn": "100", "feeAmount": "10000000000000000",
         "grossCollateralOut": "2010000000000000000", "collateralOut": "2000000000000000000"]
    }

    private func client(_ transport: TradeQuoteTransport) -> PolkamarktRPCClient {
        PolkamarktRPCClient(endpoint: URL(string: "https://example.invalid/rpc")!, transport: transport)
    }
}

private final class TradeQuoteTransport: PolkamarktHTTPTransport {
    let result: [String: Any]
    let error: Error?
    var methods: [String] = []
    var parameters: [[Any]] = []

    init(result: [String: Any], error: Error? = nil) {
        self.result = result
        self.error = error
    }

    func post(_ body: Data, to _: URL) async throws -> Data {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        methods.append(try XCTUnwrap(json["method"] as? String))
        parameters.append(try XCTUnwrap(json["params"] as? [Any]))
        if let error {
            throw error
        }
        return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": result])
    }
}
