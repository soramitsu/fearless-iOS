import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

extension PolkamarktMarketDetailViewController {
    static func tradeQuote(
        isBuy: Bool,
        marketId: String,
        outcome: PolkamarktOutcome,
        planks: BigUInt,
        rpc: PolkamarktRPCClient
    ) async throws -> (mutation: PolkamarktMutation, summary: String) {
        let mutation: PolkamarktMutation
        let quoteSummary: String
        if isBuy {
            let quote = try await rpc.quoteBuy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: planks.description
            )
            let minimum = ((BigUInt(quote.sharesOut, radix: 10) ?? .zero) * 99 / 100).description
            mutation = .buy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: quote.collateralIn,
                minSharesOut: minimum
            )
            quoteSummary =
                "Receive about \(Self.natural(quote.sharesOut)) shares" +
                "\nMarket fee: \(Self.natural(quote.feeAmount)) KUSD"
        } else {
            let quote = try await rpc.quoteSell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: planks.description
            )
            let minimum = ((BigUInt(quote.collateralOut, radix: 10) ?? .zero) * 99 / 100).description
            mutation = .sell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: quote.sharesIn,
                minCollateralOut: minimum
            )
            quoteSummary =
                "Receive about \(Self.natural(quote.collateralOut)) KUSD" +
                "\nMarket fee: \(Self.natural(quote.feeAmount)) KUSD"
        }
        return (mutation, quoteSummary)
    }

    static func natural(_ planks: String) -> String {
        guard let value = BigUInt(planks, radix: 10),
              let decimal = Decimal.fromSubstrateAmount(value, precision: Int16(PolkamarktConstants.precision)) else {
            return planks
        }
        return NSDecimalNumber(decimal: decimal).stringValue
    }
}
