import BigInt
import XCTest
@testable import fearless

final class PolkamarktReadClientCoverageTests: XCTestCase {
    func testRPCMethodsDeduplicateAndSendEmptyParameters() async throws {
        let transport =
            ReadClientTransport(responses: [.success(Data(#"{"result":{"methods":["one","one","two"]}}"#
                    .utf8))])
        let methods = try await client(transport).methods()
        XCTAssertEqual(methods, ["one", "two"])
        let request = try transport.request()
        XCTAssertEqual(request["method"] as? String, "rpc_methods")
        XCTAssertEqual((request["params"] as? [Any])?.count, 0)
        XCTAssertEqual(transport.urls, [endpoint])
    }

    func testHeaderHexIsConvertedWithoutLosingIntegerPrecision() async throws {
        for (header, expected) in [("0x0", "0"), ("0x20000000000001", "9007199254740993"), ("ff", "255")] {
            let transport =
                try ReadClientTransport(responses: [.success(data(["result": ["number": header]]))])
            let block = try await client(transport).currentBlock()
            XCTAssertEqual(block, expected)
        }
    }

    func testInvalidHeaderAndMissingResultAreRejected() async {
        for response in [#"{"result":{"number":"0xGG"}}"#, #"{"result":null}"#, #"{}"#] {
            let transport = ReadClientTransport(responses: [.success(Data(response.utf8))])
            do { _ = try await client(transport).currentBlock(); XCTFail("Expected invalid response")
            } catch {
                XCTAssertTrue(error is PolkamarktServiceError)
            }
        }
    }

    func testRPCErrorMessageAndTransportFailureArePreserved() async {
        let transport =
            ReadClientTransport(responses: [.success(Data(#"{"error":{"message":"Unavailable market"}}"#
                    .utf8))])
        do { _ = try await client(transport).methods(); XCTFail("Expected RPC error") } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "Unavailable market"
            )
        }
        let failed = ReadClientTransport(responses: [.failure(URLError(.notConnectedToInternet))])
        do { _ = try await client(failed).methods(); XCTFail("Expected transport error") } catch {
            XCTAssertEqual(
                (error as? URLError)?.code,
                .notConnectedToInternet
            )
        }
    }

    func testBuyAndSellRequestsKeepSideAndRawAmounts() async throws {
        let buy = [
            "marketId": "7",
            "outcome": "Yes",
            "collateralIn": "9007199254740993",
            "feeAmount": "1",
            "pricingCollateral": "9007199254740992",
            "sharesOut": "25"
        ]
        let sell = [
            "marketId": "7",
            "outcome": "No",
            "sharesIn": "9007199254740993",
            "grossCollateralOut": "30",
            "feeAmount": "1",
            "collateralOut": "29"
        ]
        let transport = try ReadClientTransport(responses: [
            .success(data(["result": buy])),
            .success(data(["result": sell]))
        ])
        let rpc = client(transport)
        let bought = try await rpc.quoteBuy(marketId: "7", outcome: .yes, collateralIn: "9007199254740993")
        let sold = try await rpc.quoteSell(marketId: "7", outcome: .no, sharesIn: "9007199254740993")
        XCTAssertEqual(bought.collateralIn, "9007199254740993")
        XCTAssertEqual(sold.sharesIn, "9007199254740993")
        XCTAssertEqual(try transport.request(at: 0)["method"] as? String, "polkamarkt_quoteBuy")
        XCTAssertEqual(try transport.request(at: 1)["method"] as? String, "polkamarkt_quoteSell")
        XCTAssertTrue(try XCTUnwrap(String(data: transport.bodies[0], encoding: .utf8))
            .contains(#"[7,"Yes",9007199254740993]"#))
        XCTAssertTrue(try XCTUnwrap(String(data: transport.bodies[1], encoding: .utf8))
            .contains(#"[7,"No",9007199254740993]"#))
    }

    func testInvalidUnsignedRPCParametersFailBeforeTransport() async {
        for value in ["", "-1", "1.5", " 1", "340282366920938463463374607431768211456"] {
            let transport = ReadClientTransport(responses: [])
            do { _ = try await client(transport).marketState(marketId: value); XCTFail("Invalid ID accepted")
            } catch { XCTAssertTrue(transport.bodies.isEmpty) }
        }
    }

    func testClaimableRequestEscapesAccountAndPreservesExplicitZeroPayout() async throws {
        let response: [String: Any] = [
            "marketId": 7,
            "account": "Alice",
            "traderPayout": "10",
            "claimablePayout": "0",
            "isCreator": true
        ]
        let transport = try ReadClientTransport(responses: [.success(data(["result": response]))])
        let claim = try await client(transport).claimable(account: "Alice\"\n", marketId: "7")
        XCTAssertEqual(claim.effectiveTraderPayout, "0")
        XCTAssertTrue(claim.isCreator)
        let params = try XCTUnwrap(transport.request()["params"] as? [Any])
        XCTAssertEqual(params.first as? String, "Alice\"\n")
        XCTAssertEqual(claim.yesShares, "0")
    }

    func testStateDecoderPreservesMixedNumericRepresentations() async throws {
        let state: [String: Any] = [
            "marketId": 7,
            "mechanism": "DPM",
            "virtualDepth": "340282366920938463463374607431768211455",
            "realYesShares": 12,
            "realNoShares": "13",
            "dpmCollateral": "25",
            "impliedYesProbabilityBps": 4000,
            "impliedNoProbabilityBps": 6000
        ]
        let transport = try ReadClientTransport(responses: [.success(data(["result": state]))])
        let result = try await client(transport).marketState(marketId: "7")
        XCTAssertEqual(result.marketId, "7")
        XCTAssertEqual(result.virtualDepth, "340282366920938463463374607431768211455")
        XCTAssertEqual(result.realYesShares, "12")
        XCTAssertEqual(result.realNoShares, "13")
        XCTAssertEqual(result.impliedYesProbabilityBps, "4000")
        XCTAssertEqual(result.marginalNoPriceBps, "0")
    }

    func testMarketsDiscardNullAndUntitledRowsAndPreserveFallbackMetadata() async throws {
        let response: [String: Any] = ["data": ["markets": ["edges": [
            ["node": NSNull()],
            ["node": ["id": "empty", "title": ""]],
            ["node": ["id": "9", "title": "Question", "priceYes": "0.3"]]
        ]]]]
        let transport = try ReadClientTransport(responses: [.success(data(response))])
        let markets = try await indexer(transport).markets(limit: 3)
        XCTAssertEqual(markets.count, 1)
        XCTAssertEqual(markets[0].marketId, "9")
        XCTAssertEqual(markets[0].category, "Other")
        XCTAssertEqual(markets[0].yesProbability, "0.3")
        XCTAssertEqual(markets[0].liquidityUSD, "0")
        XCTAssertFalse(markets[0].marketDescription.isEmpty)
        XCTAssertEqual(try (transport.request()["variables"] as? [String: Int])?["limit"], 3)
    }

    func testIndexerCancellationDoesNotRetryLegacySchema() async throws {
        let empty = try data(["data": ["markets": ["edges": []]]])
        let transport = ReadClientTransport(responses: [.failure(CancellationError()), .success(empty)])
        do { _ = try await indexer(transport).markets(); XCTFail("Cancellation was swallowed") } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(transport.bodies.count, 1)
    }

    func testIndexerErrorsFailClosedWhenLegacyResponseAlsoFails() async {
        let response = Data(#"{"errors":[{"message":"Schema unavailable"}]}"#.utf8)
        let transport = ReadClientTransport(responses: [.success(response), .success(response)])
        do { _ = try await indexer(transport).markets(); XCTFail("Expected error") } catch { XCTAssertEqual(
            error.localizedDescription,
            "Schema unavailable"
        ) }
        XCTAssertEqual(transport.bodies.count, 2)
    }

    func testHistoryUsesNumericFilterAndSortsLargeBlockNumbersAscending() async throws {
        let rows: [[String: Any]] = [
            ["node": ["id": "new", "blockHeight": "9007199254740994", "probability": "0.6"]],
            ["node": ["id": "old", "blockHeight": "9007199254740993", "probability": "0.5"]],
            ["node": NSNull()]
        ]
        let transport =
            try ReadClientTransport(
                responses: [.success(data(["data": ["marketSnapshots": ["edges": rows]]]))]
            )
        let history = try await indexer(transport).history(marketId: "7", limit: 2)
        XCTAssertEqual(history.map(\.id), ["old", "new"])
        XCTAssertEqual(history.map(\.probability), ["0.5", "0.6"])
        XCTAssertEqual(try transport.request()["variables"] as? [String: Int], ["marketId": 7, "limit": 2])
    }

    func testInvalidHistoryIdentifierDoesNotIssueRequest() async throws {
        let transport = ReadClientTransport(responses: [])
        let history = try await indexer(transport).history(marketId: "not-numeric")
        XCTAssertTrue(history.isEmpty)
        XCTAssertTrue(transport.bodies.isEmpty)
    }

    func testPositionsAndTradesKeepOwnershipFilterAndDescendingTradeOrder() async throws {
        let positions: [String: Any] = ["data": ["accountPositions": ["edges": [["node": [
            "id": "position",
            "marketId": "7",
            "outcome": "Yes",
            "shares": "20",
            "netCollateralPaid": "10",
            "status": "open"
        ]]]]]]
        let trades: [String: Any] = ["data": ["trades": ["edges": [
            ["node": ["id": "old", "marketId": "7", "blockNumber": "10"]],
            ["node": [
                "id": "new",
                "marketId": "7",
                "blockNumber": "11",
                "side": "sell",
                "outcome": "No",
                "collateral": "3",
                "sharesOut": "4",
                "fee": "1",
                "extrinsicHash": "0xhash"
            ]]
        ]]]]
        let transport = try ReadClientTransport(responses: [
            .success(data(positions)),
            .success(data(trades))
        ])
        let client = indexer(transport)
        let owned = try await client.positions(account: "Alice", limit: 10)
        let history = try await client.trades(account: "Alice", limit: 20)
        XCTAssertEqual(owned.first?.shares, "20")
        XCTAssertEqual(history.map(\.id), ["new", "old"])
        XCTAssertEqual(history.first?.extrinsicHash, "0xhash")
        XCTAssertEqual(history.first?.collateral, "3")
        for index in 0 ..< 2 {
            XCTAssertEqual(
                try (transport.request(at: index)["variables"] as? [String: Any])?["account"] as? String,
                "Alice"
            )
        }
    }

    func testDuplicateIndexedMarketsDoNotCrashCatalogMerge() {
        let row = market(id: "7", liquidity: "10")
        let markets = PolkamarktCatalog.merge(indexed: [row, row], runtime: [], currentBlock: "1")
        XCTAssertEqual(markets.count, 1)
        XCTAssertEqual(markets.first?.marketId, "7")
    }

    func testCatalogPrioritizesOpenMarketsThenLiquidityThenNumericIdentifier() {
        var closed = market(id: "1", liquidity: "100")
        closed.closeBlock = "1"
        // A market is only open with a known close block after the current block.
        let open = [("10", "2"), ("2", "2"), ("3", "4")].map { id, liquidity -> PolkamarktMarket in
            var row = self.market(id: id, liquidity: liquidity)
            row.closeBlock = "50"
            return row
        }
        let markets = PolkamarktCatalog.merge(
            indexed: [open[0], closed, open[1], open[2]],
            runtime: [],
            currentBlock: "1"
        )
        XCTAssertEqual(markets.map(\.marketId), ["3", "2", "10", "1"])
    }
}

private extension PolkamarktReadClientCoverageTests {
    var endpoint: URL {
        URL(string: "https://example.invalid")!
    }

    func client(_ transport: ReadClientTransport) -> PolkamarktRPCClient {
        PolkamarktRPCClient(
            endpoint: endpoint,
            transport: transport
        )
    }

    func indexer(_ transport: ReadClientTransport) -> PolkamarktIndexerClient {
        PolkamarktIndexerClient(
            endpoint: endpoint,
            transport: transport
        )
    }

    func data(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value)
    }

    func market(id: String, liquidity: String) -> PolkamarktMarket {
        PolkamarktMarket(
            marketId: id,
            conditionId: nil,
            creator: nil,
            title: "Question",
            marketDescription: "Description",
            category: "Other",
            closeBlock: nil,
            liquidityUSD: liquidity,
            volumeUSD: "0",
            yesProbability: nil,
            indexedStatus: "open",
            mechanism: nil,
            runtimeState: nil
        )
    }
}

private final class ReadClientTransport: PolkamarktHTTPTransport {
    private var responses: [Result<Data, Error>]
    var bodies: [Data] = []
    var urls: [URL] = []
    init(responses: [Result<Data, Error>]) {
        self.responses = responses
    }

    func post(_ body: Data, to url: URL) async throws -> Data {
        bodies.append(body)
        urls.append(url)
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        return try responses.removeFirst().get()
    }

    func request(at index: Int = 0) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any])
    }
}
