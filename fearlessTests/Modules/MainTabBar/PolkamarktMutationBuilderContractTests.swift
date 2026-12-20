import BigInt
@testable import fearless
import Foundation
import XCTest

final class PolkamarktMutationBuilderContractTests: XCTestCase {
    private let huge = "900719925474099312345"

    private func capabilities(pallet: Bool = true, rpc: Set<String> = ["quoteBuy", "quoteSell", "marketState", "claimable"], calls: Set<String> = ["buy", "sell", "claimMarket", "claimCreatorFees"]) -> PolkamarktRuntimeCapabilities {
        PolkamarktRuntimeCapabilities(palletAvailable: pallet, storage: ["Markets", "Conditions"], rpc: rpc, calls: calls, claimablePayoutFieldAvailable: true)
    }

    private func assertCall(_ mutation: PolkamarktMutation, name: String, fields: [String: String], outcome: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        let recorder = PolkamarktContractBuilder()
        let closure = try PolkamarktMutationCallBuilder().builder(for: mutation, capabilities: capabilities())
        XCTAssertTrue(recorder.paths.isEmpty, file: file, line: line)
        XCTAssertTrue(try closure(recorder) === recorder, file: file, line: line)
        XCTAssertEqual(recorder.paths, ["Polkamarkt." + name], file: file, line: line)
        XCTAssertEqual(recorder.encoded.count, 1, file: file, line: line)
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(recorder.encoded.first)) as? [Any])
        XCTAssertEqual(outer.count, 2, file: file, line: line)
        XCTAssertEqual(outer[0] as? String, "Polkamarkt", file: file, line: line)
        let inner = try XCTUnwrap(outer[1] as? [Any])
        XCTAssertEqual(inner.count, 2, file: file, line: line)
        XCTAssertEqual(inner[0] as? String, name, file: file, line: line)
        var arguments = try XCTUnwrap(inner[1] as? [String: Any], file: file, line: line)
        if let outcome {
            // BinaryOutcome is a runtime enum: the dynamic codec takes [variant, value], never plain text.
            let variant = try XCTUnwrap(arguments.removeValue(forKey: "outcome") as? [Any], file: file, line: line)
            XCTAssertEqual(variant.count, 2, file: file, line: line)
            XCTAssertEqual(variant.first as? String, outcome, file: file, line: line)
            XCTAssertTrue(variant.last is NSNull, file: file, line: line)
        }
        XCTAssertEqual(arguments as? [String: String], fields, file: file, line: line)
    }

    func testBuyYesPreservesLargeDecimalStringsAndExactWireKeys() throws {
        try assertCall(.buy(marketId: huge, outcome: .yes, collateralIn: huge, minSharesOut: "123"), name: "buy", fields: ["market_id": huge, "collateral_in": huge, "min_shares_out": "123"], outcome: "Yes")
    }

    func testBuyNoPreservesIndependentMarketAmountAndMinimum() throws {
        try assertCall(.buy(marketId: "7", outcome: .no, collateralIn: "101", minSharesOut: "98"), name: "buy", fields: ["market_id": "7", "collateral_in": "101", "min_shares_out": "98"], outcome: "No")
    }

    func testSellNoPreservesLargeShareAmountWithoutFloatConversion() throws {
        try assertCall(.sell(marketId: "8", outcome: .no, sharesIn: huge, minCollateralOut: "99"), name: "sell", fields: ["market_id": "8", "shares_in": huge, "min_collateral_out": "99"], outcome: "No")
    }

    func testSellYesKeepsCollateralMinimumDistinctFromInputShares() throws {
        try assertCall(.sell(marketId: "9", outcome: .yes, sharesIn: "203", minCollateralOut: "151"), name: "sell", fields: ["market_id": "9", "shares_in": "203", "min_collateral_out": "151"], outcome: "Yes")
    }

    func testTraderClaimEncodesOnlyTheExactMarketId() throws {
        try assertCall(.claimTrader(marketId: huge), name: "claimMarket", fields: ["market_id": huge])
    }

    func testCreatorClaimEncodesOnlyTheExactMarketId() throws {
        try assertCall(.claimCreator(marketId: "42"), name: "claimCreatorFees", fields: ["market_id": "42"])
    }

    func testEveryClosureUsesTheRuntimeResolvedCallSpelling() throws {
        let caps = capabilities(calls: ["BUY", "SeLl", "claim_market", "claim_creator_fees"])
        let mutations: [PolkamarktMutation] = [.buy(marketId: "1", outcome: .yes, collateralIn: "1", minSharesOut: "1"), .sell(marketId: "2", outcome: .no, sharesIn: "2", minCollateralOut: "1"), .claimTrader(marketId: "3"), .claimCreator(marketId: "4")]
        let recorder = PolkamarktContractBuilder()
        for mutation in mutations { _ = try PolkamarktMutationCallBuilder().builder(for: mutation, capabilities: caps)(recorder) }
        XCTAssertEqual(recorder.paths, ["Polkamarkt.BUY", "Polkamarkt.SeLl", "Polkamarkt.claim_market", "Polkamarkt.claim_creator_fees"])
    }

    func testTradeClosuresRequirePalletBothQuotesMarketStateAndBothCalls() {
        let buy = PolkamarktMutation.buy(marketId: "1", outcome: .yes, collateralIn: "10", minSharesOut: "9")
        let sell = PolkamarktMutation.sell(marketId: "1", outcome: .yes, sharesIn: "10", minCollateralOut: "9")
        let cases = [capabilities(pallet: false)] + ["quoteBuy", "quoteSell", "marketState"].map { missing in capabilities(rpc: Set(["quoteBuy", "quoteSell", "marketState", "claimable"].filter { $0 != missing })) } + ["buy", "sell"].map { missing in capabilities(calls: Set(["buy", "sell", "claimMarket", "claimCreatorFees"].filter { $0 != missing })) }
        for caps in cases {
            XCTAssertFalse(caps.canTrade)
            for mutation in [buy, sell] {
                XCTAssertThrowsError(try PolkamarktMutationCallBuilder().builder(for: mutation, capabilities: caps)) { error in
                    guard case PolkamarktServiceError.unavailable = error else { return XCTFail("Unexpected error: \(error)") }
                }
            }
        }
    }

    func testClaimsRequireClaimableRPCAndTheirOwnCall() {
        for mutation in [PolkamarktMutation.claimTrader(marketId: "7"), .claimCreator(marketId: "7")] {
            for caps in [capabilities(rpc: []), capabilities(calls: [])] {
                XCTAssertThrowsError(try PolkamarktMutationCallBuilder().builder(for: mutation, capabilities: caps)) { error in
                    guard case PolkamarktServiceError.unavailable = error else { return XCTFail("Unexpected error: \(error)") }
                }
            }
        }
    }

    func testTraderAndCreatorClaimsRemainIndependentOfTradeCapabilities() throws {
        let recorder = PolkamarktContractBuilder()
        _ = try PolkamarktMutationCallBuilder().builder(for: .claimTrader(marketId: "1"), capabilities: capabilities(rpc: ["claimable"], calls: ["claimMarket"]))(recorder)
        _ = try PolkamarktMutationCallBuilder().builder(for: .claimCreator(marketId: "2"), capabilities: capabilities(rpc: ["claimable"], calls: ["claimCreatorFees"]))(recorder)
        XCTAssertEqual(recorder.paths, ["Polkamarkt.claimMarket", "Polkamarkt.claimCreatorFees"])
    }

    func testAddingFailurePreservesExactErrorAndAllowsExplicitRetry() throws {
        let recorder = PolkamarktContractBuilder()
        let error = PolkamarktContractFailure()
        recorder.failure = error
        let closure = try PolkamarktMutationCallBuilder().builder(for: .claimTrader(marketId: "5"), capabilities: capabilities())
        XCTAssertThrowsError(try closure(recorder)) { XCTAssertTrue(($0 as? PolkamarktContractFailure) === error) }
        XCTAssertTrue(recorder.encoded.isEmpty)
        XCTAssertTrue(recorder.paths.isEmpty)
        recorder.failure = nil
        XCTAssertTrue(try closure(recorder) === recorder)
        XCTAssertEqual(recorder.paths, ["Polkamarkt.claimMarket"])
    }

    func testDeferredClosureUsesEachSuppliedBuilderWithoutHiddenState() throws {
        let closure = try PolkamarktMutationCallBuilder().builder(for: .sell(marketId: "12", outcome: .no, sharesIn: "30", minCollateralOut: "11"), capabilities: capabilities())
        let first = PolkamarktContractBuilder(), second = PolkamarktContractBuilder()
        XCTAssertTrue(try closure(first) === first)
        XCTAssertTrue(second.paths.isEmpty)
        XCTAssertTrue(try closure(second) === second)
        XCTAssertEqual(first.encoded, second.encoded)
        XCTAssertEqual(first.paths, ["Polkamarkt.sell"])
    }

    func testCapabilityNamesAcceptPrefixCaseAndUnderscoreVariants() {
        let caps = PolkamarktRuntimeCapabilities(palletAvailable: true, storage: ["POLKAMARKT_MARKETS", "conditions"], rpc: ["POLKAMARKT_QUOTE_BUY", "polkamarkt_quote_sell", "market_state"], calls: ["BUY", "sell"], claimablePayoutFieldAvailable: false)
        XCTAssertTrue(caps.canBrowseRuntime)
        XCTAssertTrue(caps.canTrade)
        XCTAssertNil(caps.tradingUnavailableReason)
        XCTAssertFalse(caps.canReadClaims)
        XCTAssertNil(caps.resolvedCallName("claimMarket"))
    }

    func testMissingPalletAndMissingQuotesGiveActionableDistinctReasons() {
        XCTAssertEqual(capabilities(pallet: false).tradingUnavailableReason, "The connected SORA runtime does not expose the Polkamarkt pallet.")
        XCTAssertEqual(capabilities(rpc: ["marketState"]).tradingUnavailableReason, "Required Polkamarkt quote or trade capabilities are unavailable on this runtime.")
        XCTAssertFalse(PolkamarktRuntimeCapabilities(palletAvailable: true, storage: ["Markets"], rpc: [], calls: [], claimablePayoutFieldAvailable: false).canBrowseRuntime)
    }
}
