import BigInt
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktTradeInputContractTests: XCTestCase {
    func testBuyTrailingTextCannotRequestQuote() async throws { try await check("1abc", buy: true) }
    func testSellTrailingTextCannotRequestQuote() async throws { try await check("0.5junk", buy: false) }
    func testTrailingNewlineCannotRequestQuote() async throws { try await check("0.5\n", buy: true) }
    func testMalformedNumberCannotRequestQuote() async throws { try await check("invalid", buy: true) }
    func testMissingAmountCannotRequestQuote() async throws { try await check(nil, buy: true) }
    func testZeroCannotRequestQuote() async throws { try await check("0", buy: false) }
    func testNegativeAmountCannotRequestQuote() async throws { try await check("-1", buy: true) }
    func testPositiveSubPlankAmountCannotRequestZeroQuote() async throws {
        try await check("0.0000000000000000001", buy: true)
    }

    func testValidBuyReachesRuntimeWithExactRawAmount() async throws {
        try await check("1.25", buy: true, amount: "1250000000000000000")
    }

    func testValidSellReachesRuntimeWithExactRawAmount() async throws {
        try await check(".5", buy: false, amount: "500000000000000000")
    }

    private func check(_ text: String?, buy: Bool, amount: String? = nil) async throws {
        let fixture = try PolkamarktScreenFixture(); fixture.attach()
        defer { fixture.closeWindow() }
        let transport = TradeInputTransport()
        let executor = TradeInputExecutor()
        let service = PolkamarktMutationService(
            initialCapabilities: PolkamarktRuntimeCapabilities(
                palletAvailable: true, storage: [], rpc: [], calls: [], claimablePayoutFieldAvailable: false
            ), callBuilder: PolkamarktMutationCallBuilder(), submissionAuthorizer: TradeInputAuthorizer(),
            initialExecutor: executor, mutationsEnabled: { true }, disclaimerAccepted: { true }
        )
        // Invoke the controller's exact Get quote action handler. Authentication and
        // confirmation remain outside this input contract; no keychain or network is used.
        fixture.controller.quoteTrade(
            text: text, isBuy: buy, outcome: .yes,
            rpc: PolkamarktRPCClient(endpoint: URL(string: "https://quote.invalid")!, transport: transport),
            mutationService: service
        )
        for _ in 0 ..< 300 {
            if fixture.controller.presentedViewController != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let alert = try XCTUnwrap(fixture.controller.presentedViewController as? UIAlertController)
        let requests = await transport.requests
        if let amount {
            XCTAssertEqual(alert.title, "Quote unavailable")
            XCTAssertEqual(requests.count, 1)
            XCTAssertEqual(requests.first?["method"] as? String, buy ? "polkamarkt_quoteBuy" : "polkamarkt_quoteSell")
            let params = try XCTUnwrap(requests.first?["params"] as? [Any])
            XCTAssertEqual(String(describing: params[2]), amount)
        } else {
            XCTAssertEqual(alert.title, "Invalid amount")
            XCTAssertTrue(requests.isEmpty, "Invalid input must not reach the runtime")
        }
        XCTAssertEqual(executor.calls, 0)
    }
}

private actor TradeInputTransport: PolkamarktHTTPTransport {
    private(set) var requests: [[String: Any]] = []
    func post(_ body: Data, to _: URL) async throws -> Data {
        requests.append(try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]))
        throw URLError(.notConnectedToInternet)
    }
}

private final class TradeInputExecutor: PolkamarktMutationExtrinsicExecuting {
    private(set) var calls = 0
    func estimateFee(_: @escaping ExtrinsicBuilderClosure) async throws -> RuntimeDispatchInfo {
        calls += 1; throw URLError(.notConnectedToInternet)
    }

    func submit(_: @escaping ExtrinsicBuilderClosure) async throws -> String {
        calls += 1; throw URLError(.notConnectedToInternet)
    }
}

private struct TradeInputAuthorizer: PolkamarktMutationSubmissionAuthorizing {
    func authorize(_: PolkamarktMutation) async throws -> PolkamarktAuthorizedSubmission {
        throw PolkamarktServiceError.watchOnly
    }
}
