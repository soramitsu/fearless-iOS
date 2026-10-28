import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

enum PolkamarktConstants {
    static let soraChainId = ReviewedXcmRouteRegistry.soraChainId
    static let collateralAssetId = "0x02000c0000000000000000000000000000000000000000000000000000000000"
    static let collateralSymbol = "KUSD"
    static let feeAssetId = "0x0200000000000000000000000000000000000000000000000000000000000000"
    static let feeSymbol = "XOR"
    static let precision: UInt16 = 18
}

struct PolkamarktAccountCapability: Equatable {
    let hasSoraAccount: Bool
    let collateralAssetKey: AssetKey?
    let feeAssetKey: AssetKey?
    let collateralSpendable: BigUInt?
    let feeSpendable: BigUInt?

    func failureReason(
        requiredCollateral: BigUInt? = nil,
        requiredFee: BigUInt? = nil
    ) -> String? {
        guard hasSoraAccount else {
            return "Add a SORA account to use Polkamarkt."
        }
        guard collateralAssetKey != nil else {
            return "The verified KUSD collateral asset is unavailable in the current SORA registry."
        }
        guard feeAssetKey != nil else {
            return "The verified XOR fee asset is unavailable in the current SORA registry."
        }
        guard let feeSpendable else {
            return "The XOR balance is unavailable. Refresh SORA before submitting an action."
        }
        guard feeSpendable > .zero else {
            return "Fund XOR to pay SORA network fees."
        }
        if let requiredFee, feeSpendable < requiredFee {
            return "Insufficient XOR to pay the current SORA network fee."
        }
        if let requiredCollateral {
            guard let collateralSpendable else {
                return "The KUSD balance is unavailable. Refresh SORA before buying."
            }
            guard collateralSpendable >= requiredCollateral else {
                return "Insufficient KUSD collateral for this buy."
            }
        }
        return nil
    }
}

protocol PolkamarktAccountCapabilityProviding {
    func accountCapability() async -> PolkamarktAccountCapability
}

final class PolkamarktAccountCapabilityProvider: PolkamarktAccountCapabilityProviding {
    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let accountInfoRemoteService: AccountInfoRemoteService

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        accountInfoRemoteService: AccountInfoRemoteService? = nil
    ) {
        self.wallet = wallet
        self.chain = chain

        if let accountInfoRemoteService {
            self.accountInfoRemoteService = accountInfoRemoteService
        } else {
            let storagePerformer = SSFStorageQueryKit.StorageRequestPerformerDefault(
                chainRegistry: ChainRegistryFacade.sharedRegistry
            )
            self.accountInfoRemoteService = AccountInfoRemoteServiceDefault(
                storagePerformer: storagePerformer
            )
        }
    }

    func accountCapability() async -> PolkamarktAccountCapability {
        let hasAccount = wallet.fetch(for: chain.accountRequest()) != nil
        let collateralMatches = chain.chainAssets.filter {
            $0.asset.currencyId == PolkamarktConstants.collateralAssetId
        }
        let feeMatches = chain.chainAssets.filter {
            $0.asset.currencyId == PolkamarktConstants.feeAssetId
        }
        let collateral = collateralMatches.count == 1 ? collateralMatches[0] : nil
        let fee = feeMatches.count == 1 ? feeMatches[0] : nil

        guard hasAccount, let collateral, let fee else {
            return PolkamarktAccountCapability(
                hasSoraAccount: hasAccount,
                collateralAssetKey: collateral?.assetKey,
                feeAssetKey: fee?.assetKey,
                collateralSpendable: nil,
                feeSpendable: nil
            )
        }

        // Mutations use an authoritative runtime read instead of the portfolio
        // cache. A failed endpoint read therefore fails closed rather than
        // accepting a stale KUSD or XOR balance.
        let accountInfos = try? await accountInfoRemoteService.fetchAccountInfos(
            for: chain,
            wallet: wallet
        )
        let collateralInfo: AccountInfo? = accountInfos.flatMap {
            $0[collateral.chainAssetId] ?? nil
        }
        let feeInfo: AccountInfo? = accountInfos.flatMap {
            $0[fee.chainAssetId] ?? nil
        }
        return PolkamarktAccountCapability(
            hasSoraAccount: true,
            collateralAssetKey: collateral.assetKey,
            feeAssetKey: fee.assetKey,
            collateralSpendable: collateralInfo?.data.sendAvailable,
            feeSpendable: feeInfo?.data.sendAvailable
        )
    }
}

enum PolkamarktOutcome: String, Codable, CaseIterable {
    case yes = "Yes"
    case no = "No"

    init?(caseInsensitive value: String) {
        switch value.lowercased() {
        case "yes": self = .yes
        case "no": self = .no
        default: return nil
        }
    }
}

enum PolkamarktDisplayStatus: String, Equatable {
    case open
    case closed
    case resolved
    case cancelled

    var isOpen: Bool { self == .open }
}

struct PolkamarktMarket: Equatable {
    let marketId: String
    var conditionId: String?
    var creator: String?
    var title: String
    var marketDescription: String
    var category: String
    var closeBlock: String?
    var liquidityUSD: String
    var volumeUSD: String
    var yesProbability: String?
    var indexedStatus: String?
    var mechanism: String?
    var runtimeState: PolkamarktMarketState?

    func displayStatus(currentBlock: String) -> PolkamarktDisplayStatus {
        let normalizedStatus = indexedStatus?.lowercased() ?? ""
        if normalizedStatus.contains("cancel") { return .cancelled }
        if normalizedStatus.contains("resolv") || normalizedStatus.contains("final") { return .resolved }

        guard let closeBlock = closeBlock.flatMap({ BigUInt($0, radix: 10) }),
              let current = BigUInt(currentBlock, radix: 10) else {
            return normalizedStatus == "closed" ? .closed : .open
        }

        return current >= closeBlock ? .closed : .open
    }
}

struct PolkamarktRuntimeMarketEntry: Equatable, Decodable {
    let marketId: String
    let conditionId: String?
    let creator: String?
    let closeBlock: String?
    let status: String?
    let mechanism: String?
    let question: String?
    let category: String?

    private enum CodingKeys: String, CodingKey {
        case marketId, conditionId, creator, closeBlock, status, mechanism, question, category
    }

    init(
        marketId: String,
        conditionId: String?,
        creator: String?,
        closeBlock: String?,
        status: String?,
        mechanism: String?,
        question: String?,
        category: String?
    ) {
        self.marketId = marketId
        self.conditionId = conditionId
        self.creator = creator
        self.closeBlock = closeBlock
        self.status = status
        self.mechanism = mechanism
        self.question = question
        self.category = category
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        conditionId = try container.polkamarktString(forKey: .conditionId)
        creator = try container.decodeIfPresent(String.self, forKey: .creator)
        closeBlock = try container.polkamarktString(forKey: .closeBlock)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        mechanism = try container.decodeIfPresent(String.self, forKey: .mechanism)
        question = try container.decodeIfPresent(String.self, forKey: .question)
        category = try container.decodeIfPresent(String.self, forKey: .category)
    }
}

struct PolkamarktMarketState: Equatable, Decodable {
    let marketId: String
    let mechanism: String
    let virtualDepth: String
    let realYesShares: String
    let realNoShares: String
    let dpmCollateral: String
    let marginalYesPriceBps: String
    let marginalNoPriceBps: String
    let impliedYesProbabilityBps: String
    let impliedNoProbabilityBps: String

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case marketId, mechanism, virtualDepth, realYesShares, realNoShares, dpmCollateral
        case marginalYesPriceBps, marginalNoPriceBps, impliedYesProbabilityBps, impliedNoProbabilityBps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        mechanism = try container.decodeIfPresent(String.self, forKey: .mechanism) ?? ""
        virtualDepth = try container.polkamarktString(forKey: .virtualDepth) ?? "0"
        realYesShares = try container.polkamarktString(forKey: .realYesShares) ?? "0"
        realNoShares = try container.polkamarktString(forKey: .realNoShares) ?? "0"
        dpmCollateral = try container.polkamarktString(forKey: .dpmCollateral) ?? "0"
        marginalYesPriceBps = try container.polkamarktString(forKey: .marginalYesPriceBps) ?? "0"
        marginalNoPriceBps = try container.polkamarktString(forKey: .marginalNoPriceBps) ?? "0"
        impliedYesProbabilityBps = try container.polkamarktString(forKey: .impliedYesProbabilityBps) ?? "0"
        impliedNoProbabilityBps = try container.polkamarktString(forKey: .impliedNoProbabilityBps) ?? "0"
    }
}

struct PolkamarktBuyQuote: Equatable, Decodable {
    let marketId: String
    let outcome: String
    let collateralIn: String
    let feeAmount: String
    let pricingCollateral: String
    let sharesOut: String

    private enum CodingKeys: String, CodingKey {
        case marketId, outcome, collateralIn, feeAmount, pricingCollateral, sharesOut
    }

    init(
        marketId: String,
        outcome: String,
        collateralIn: String,
        feeAmount: String,
        pricingCollateral: String,
        sharesOut: String
    ) {
        self.marketId = marketId
        self.outcome = outcome
        self.collateralIn = collateralIn
        self.feeAmount = feeAmount
        self.pricingCollateral = pricingCollateral
        self.sharesOut = sharesOut
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        outcome = try container.decode(String.self, forKey: .outcome)
        collateralIn = try container.polkamarktString(forKey: .collateralIn) ?? "0"
        feeAmount = try container.polkamarktString(forKey: .feeAmount) ?? "0"
        pricingCollateral = try container.polkamarktString(forKey: .pricingCollateral) ?? "0"
        sharesOut = try container.polkamarktString(forKey: .sharesOut) ?? "0"
    }
}

struct PolkamarktSellQuote: Equatable, Decodable {
    let marketId: String
    let outcome: String
    let sharesIn: String
    let grossCollateralOut: String
    let feeAmount: String
    let collateralOut: String

    private enum CodingKeys: String, CodingKey {
        case marketId, outcome, sharesIn, grossCollateralOut, feeAmount, collateralOut
    }

    init(
        marketId: String,
        outcome: String,
        sharesIn: String,
        grossCollateralOut: String,
        feeAmount: String,
        collateralOut: String
    ) {
        self.marketId = marketId
        self.outcome = outcome
        self.sharesIn = sharesIn
        self.grossCollateralOut = grossCollateralOut
        self.feeAmount = feeAmount
        self.collateralOut = collateralOut
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        outcome = try container.decode(String.self, forKey: .outcome)
        sharesIn = try container.polkamarktString(forKey: .sharesIn) ?? "0"
        grossCollateralOut = try container.polkamarktString(forKey: .grossCollateralOut) ?? "0"
        feeAmount = try container.polkamarktString(forKey: .feeAmount) ?? "0"
        collateralOut = try container.polkamarktString(forKey: .collateralOut) ?? "0"
    }
}

struct PolkamarktClaimable: Equatable, Decodable {
    let marketId: String
    let account: String
    let status: String
    let resolutionOutcome: String?
    let yesShares: String
    let noShares: String
    let netCollateralPaid: String
    let traderPayout: String
    let claimablePayout: String?
    let creatorFees: String
    let isCreator: Bool

    private enum CodingKeys: String, CodingKey {
        case marketId, account, status, resolutionOutcome, yesShares, noShares, netCollateralPaid
        case traderPayout, claimablePayout, creatorFees, isCreator
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        account = try container.decodeIfPresent(String.self, forKey: .account) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        resolutionOutcome = try container.decodeIfPresent(String.self, forKey: .resolutionOutcome)
        yesShares = try container.polkamarktString(forKey: .yesShares) ?? "0"
        noShares = try container.polkamarktString(forKey: .noShares) ?? "0"
        netCollateralPaid = try container.polkamarktString(forKey: .netCollateralPaid) ?? "0"
        traderPayout = try container.polkamarktString(forKey: .traderPayout) ?? "0"
        claimablePayout = try container.polkamarktString(forKey: .claimablePayout)
        creatorFees = try container.polkamarktString(forKey: .creatorFees) ?? "0"
        isCreator = try container.decodeIfPresent(Bool.self, forKey: .isCreator) ?? false
    }

    var effectiveTraderPayout: String {
        claimablePayout ?? traderPayout
    }
}

struct PolkamarktHistoryPoint: Equatable, Decodable {
    let id: String
    let marketId: String?
    let timestamp: String?
    let blockHeight: String?
    let probability: String
    let priceYes: String?
    let priceNo: String?
    let liquidityUSD: String?
    let volumeUSD: String?
    let status: String?

    private enum CodingKeys: String, CodingKey {
        case id, marketId, timestamp, blockHeight, probability, priceYes, priceNo, liquidityUSD, volumeUSD, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        marketId = try container.polkamarktString(forKey: .marketId)
        timestamp = try container.polkamarktString(forKey: .timestamp)
        blockHeight = try container.polkamarktString(forKey: .blockHeight)
        probability = try container.polkamarktString(forKey: .probability) ?? "0"
        priceYes = try container.polkamarktString(forKey: .priceYes)
        priceNo = try container.polkamarktString(forKey: .priceNo)
        liquidityUSD = try container.polkamarktString(forKey: .liquidityUSD)
        volumeUSD = try container.polkamarktString(forKey: .volumeUSD)
        status = try container.decodeIfPresent(String.self, forKey: .status)
    }
}

struct PolkamarktPosition: Equatable, Decodable {
    let id: String
    let marketId: String
    let outcome: String
    let shares: String
    let netCollateralPaid: String
    let status: String

    private enum CodingKeys: String, CodingKey {
        case id, marketId, outcome, shares, netCollateralPaid, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        outcome = try container.decodeIfPresent(String.self, forKey: .outcome) ?? ""
        shares = try container.polkamarktString(forKey: .shares) ?? "0"
        netCollateralPaid = try container.polkamarktString(forKey: .netCollateralPaid) ?? "0"
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
    }
}

struct PolkamarktTrade: Equatable, Decodable {
    let id: String
    let marketId: String
    let side: String
    let outcome: String
    let collateral: String
    let sharesOut: String
    let fee: String
    let blockNumber: String
    let extrinsicHash: String?

    private enum CodingKeys: String, CodingKey {
        case id, marketId, side, outcome, collateral, sharesOut, fee, blockNumber, extrinsicHash
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        marketId = try container.polkamarktString(forKey: .marketId) ?? ""
        side = try container.decodeIfPresent(String.self, forKey: .side) ?? ""
        outcome = try container.decodeIfPresent(String.self, forKey: .outcome) ?? ""
        collateral = try container.polkamarktString(forKey: .collateral) ?? "0"
        sharesOut = try container.polkamarktString(forKey: .sharesOut) ?? "0"
        fee = try container.polkamarktString(forKey: .fee) ?? "0"
        blockNumber = try container.polkamarktString(forKey: .blockNumber) ?? "0"
        extrinsicHash = try container.decodeIfPresent(String.self, forKey: .extrinsicHash)
    }
}

struct PolkamarktIndexedAccountActivity: Decodable {
    let positions: [PolkamarktPosition]
    let trades: [PolkamarktTrade]
}

private extension KeyedDecodingContainer {
    func polkamarktString(forKey key: Key) throws -> String? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        if let value = try? decode(String.self, forKey: key) { return value }
        if let value = try? decode(UInt64.self, forKey: key) { return String(value) }
        if let value = try? decode(Int64.self, forKey: key) { return String(value) }
        if let value = try? decode(Decimal.self, forKey: key) {
            return NSDecimalNumber(decimal: value).stringValue
        }
        return nil
    }
}

enum PolkamarktCatalog {
    static func merge(
        indexed: [PolkamarktMarket],
        runtime: [PolkamarktRuntimeMarketEntry],
        states: [String: PolkamarktMarketState] = [:],
        currentBlock: String
    ) -> [PolkamarktMarket] {
        var indexedById = Dictionary(indexed.map { ($0.marketId, $0) }, uniquingKeysWith: { first, _ in first })

        runtime.forEach { entry in
            if var market = indexedById[entry.marketId] {
                market.conditionId = entry.conditionId ?? market.conditionId
                market.creator = entry.creator ?? market.creator
                market.closeBlock = entry.closeBlock ?? market.closeBlock
                market.indexedStatus = entry.status ?? market.indexedStatus
                market.mechanism = entry.mechanism ?? market.mechanism
                market.runtimeState = states[entry.marketId]
                indexedById[entry.marketId] = market
            } else {
                indexedById[entry.marketId] = PolkamarktMarket(
                    marketId: entry.marketId,
                    conditionId: entry.conditionId,
                    creator: entry.creator,
                    title: entry.question ?? "SORA market #\(entry.marketId)",
                    marketDescription: "Read directly from the SORA runtime while the indexer catches up.",
                    category: entry.category ?? "Other",
                    closeBlock: entry.closeBlock,
                    liquidityUSD: states[entry.marketId]?.dpmCollateral ?? "0",
                    volumeUSD: "0",
                    yesProbability: states[entry.marketId].map {
                        decimalProbability(fromBasisPoints: $0.impliedYesProbabilityBps)
                    },
                    indexedStatus: entry.status,
                    mechanism: entry.mechanism,
                    runtimeState: states[entry.marketId]
                )
            }
        }

        states.forEach { marketId, state in
            guard var market = indexedById[marketId] else { return }
            market.runtimeState = state
            market.mechanism = state.mechanism.isEmpty ? market.mechanism : state.mechanism
            market.liquidityUSD = state.dpmCollateral
            market.yesProbability = decimalProbability(fromBasisPoints: state.impliedYesProbabilityBps)
            indexedById[marketId] = market
        }

        return indexedById.values.sorted { lhs, rhs in
            let lhsOpen = lhs.displayStatus(currentBlock: currentBlock).isOpen
            let rhsOpen = rhs.displayStatus(currentBlock: currentBlock).isOpen
            if lhsOpen != rhsOpen { return lhsOpen && !rhsOpen }

            let lhsLiquidity = Decimal(string: lhs.liquidityUSD, locale: Locale(identifier: "en_US_POSIX")) ?? .zero
            let rhsLiquidity = Decimal(string: rhs.liquidityUSD, locale: Locale(identifier: "en_US_POSIX")) ?? .zero
            if lhsLiquidity != rhsLiquidity { return lhsLiquidity > rhsLiquidity }

            let lhsId = BigUInt(lhs.marketId, radix: 10) ?? .zero
            let rhsId = BigUInt(rhs.marketId, radix: 10) ?? .zero
            return lhsId < rhsId
        }
    }

    static func activeMarkets(_ markets: [PolkamarktMarket], currentBlock: String) -> [PolkamarktMarket] {
        markets.filter { $0.displayStatus(currentBlock: currentBlock).isOpen }
    }

    private static func decimalProbability(fromBasisPoints value: String) -> String {
        guard let bps = Decimal(string: value) else { return "0" }
        return NSDecimalNumber(decimal: bps / 10000).stringValue
    }
}

enum PolkamarktRPCParameter: Equatable {
    case unsignedInteger(String)
    case text(String)
}

enum PolkamarktRPCRequestBuilder {
    enum Error: Swift.Error {
        case invalidMethod
        case invalidUnsignedInteger
        case unsignedIntegerOverflow
    }

    private static let maximumU128 = (BigUInt(1) << 128) - 1

    static func parametersJSON(_ parameters: [PolkamarktRPCParameter]) throws -> String {
        let values = try parameters.map { parameter -> String in
            switch parameter {
            case let .unsignedInteger(value):
                guard value.isNotEmpty,
                      value.allSatisfy(\.isNumber),
                      let number = BigUInt(value, radix: 10) else {
                    throw Error.invalidUnsignedInteger
                }
                guard number <= maximumU128 else { throw Error.unsignedIntegerOverflow }
                return number.description
            case let .text(value):
                let data = try JSONSerialization.data(withJSONObject: [value], options: [])
                let array = String(decoding: data, as: UTF8.self)
                return String(array.dropFirst().dropLast())
            }
        }
        return "[\(values.joined(separator: ","))]"
    }

    static func requestData(
        method: String,
        parameters: [PolkamarktRPCParameter],
        identifier: UInt64 = 1
    ) throws -> Data {
        guard method.isNotEmpty,
              method.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            throw Error.invalidMethod
        }
        let params = try parametersJSON(parameters)
        return Data("{\"jsonrpc\":\"2.0\",\"id\":\(identifier),\"method\":\"\(method)\",\"params\":\(params)}".utf8)
    }
}

protocol PolkamarktHTTPTransport {
    func post(_ body: Data, to url: URL) async throws -> Data
}

struct PolkamarktURLSessionTransport: PolkamarktHTTPTransport {
    func post(_ body: Data, to url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            URLSession.shared.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data,
                      let http = response as? HTTPURLResponse,
                      (200 ... 299).contains(http.statusCode) else {
                    continuation.resume(throwing: PolkamarktServiceError.invalidResponse)
                    return
                }
                continuation.resume(returning: data)
            }.resume()
        }
    }
}

enum PolkamarktServiceError: LocalizedError {
    case unavailable(String)
    case invalidResponse
    case rpc(String)
    case watchOnly
    case actionsPaused

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason): return reason
        case .invalidResponse: return "The Polkamarkt service returned an invalid response."
        case let .rpc(message): return message
        case .watchOnly: return "A local SORA signing key is required. This wallet is watch-only or uses unsupported external signing."
        case .actionsPaused: return "Polkamarkt actions are temporarily disabled by the remote safety switch."
        }
    }
}

private struct PolkamarktRPCEnvelope<Result: Decodable>: Decodable {
    struct RPCError: Decodable { let message: String }
    let result: Result?
    let error: RPCError?
}

private struct PolkamarktRPCMethods: Decodable { let methods: [String] }
private struct PolkamarktHeader: Decodable { let number: String }

final class PolkamarktRPCClient {
    let endpoint: URL
    private let transport: PolkamarktHTTPTransport

    init(endpoint: URL, transport: PolkamarktHTTPTransport = PolkamarktURLSessionTransport()) {
        self.endpoint = endpoint
        self.transport = transport
    }

    func methods() async throws -> Set<String> {
        let value: PolkamarktRPCMethods = try await send(method: "rpc_methods", parameters: [])
        return Set(value.methods)
    }

    func currentBlock() async throws -> String {
        let header: PolkamarktHeader = try await send(method: "chain_getHeader", parameters: [])
        let raw = header.number.hasPrefix("0x") ? String(header.number.dropFirst(2)) : header.number
        guard let number = BigUInt(raw, radix: 16) else { throw PolkamarktServiceError.invalidResponse }
        return number.description
    }

    func marketState(marketId: String) async throws -> PolkamarktMarketState {
        try await send(
            method: "polkamarkt_marketState",
            parameters: [.unsignedInteger(marketId)]
        )
    }

    func quoteBuy(
        marketId: String,
        outcome: PolkamarktOutcome,
        collateralIn: String
    ) async throws -> PolkamarktBuyQuote {
        try await send(
            method: "polkamarkt_quoteBuy",
            parameters: [.unsignedInteger(marketId), .text(outcome.rawValue), .unsignedInteger(collateralIn)]
        )
    }

    func quoteSell(
        marketId: String,
        outcome: PolkamarktOutcome,
        sharesIn: String
    ) async throws -> PolkamarktSellQuote {
        try await send(
            method: "polkamarkt_quoteSell",
            parameters: [.unsignedInteger(marketId), .text(outcome.rawValue), .unsignedInteger(sharesIn)]
        )
    }

    func claimable(account: String, marketId: String) async throws -> PolkamarktClaimable {
        try await send(
            method: "polkamarkt_claimable",
            parameters: [.text(account), .unsignedInteger(marketId)]
        )
    }

    private func send<Result: Decodable>(
        method: String,
        parameters: [PolkamarktRPCParameter]
    ) async throws -> Result {
        let body = try PolkamarktRPCRequestBuilder.requestData(method: method, parameters: parameters)
        let data = try await transport.post(body, to: endpoint)
        let envelope = try JSONDecoder().decode(PolkamarktRPCEnvelope<Result>.self, from: data)
        if let error = envelope.error { throw PolkamarktServiceError.rpc(error.message) }
        guard let result = envelope.result else { throw PolkamarktServiceError.invalidResponse }
        return result
    }
}

private struct PolkamarktGraphQLError: Decodable { let message: String }

private struct PolkamarktGraphQLResponse<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [PolkamarktGraphQLError]?
}

struct PolkamarktMarketNode: Decodable {
    let id: String
    let marketId: String?
    let conditionId: String?
    let creator: String?
    let title: String?
    let description: String?
    let category: String?
    let closeBlock: String?
    let liquidityUSD: String?
    let volumeUSD: String?
    let priceYes: String?
    let probability: String?
    let status: String?
    let mechanism: String?

    private enum CodingKeys: String, CodingKey {
        case id, marketId, conditionId, creator, title, description, category, closeBlock
        case liquidityUSD, volumeUSD, priceYes, probability, status, mechanism
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        marketId = try container.polkamarktString(forKey: .marketId)
        conditionId = try container.polkamarktString(forKey: .conditionId)
        creator = try container.decodeIfPresent(String.self, forKey: .creator)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        closeBlock = try container.polkamarktString(forKey: .closeBlock)
        liquidityUSD = try container.polkamarktString(forKey: .liquidityUSD)
        volumeUSD = try container.polkamarktString(forKey: .volumeUSD)
        priceYes = try container.polkamarktString(forKey: .priceYes)
        probability = try container.polkamarktString(forKey: .probability)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        mechanism = try container.decodeIfPresent(String.self, forKey: .mechanism)
    }

    var market: PolkamarktMarket? {
        guard let title, !title.isEmpty else { return nil }
        return PolkamarktMarket(
            marketId: marketId ?? id,
            conditionId: conditionId,
            creator: creator,
            title: title,
            marketDescription: description ?? "Review the SORA oracle and resolution source before trading.",
            category: category ?? "Other",
            closeBlock: closeBlock,
            liquidityUSD: liquidityUSD ?? "0",
            volumeUSD: volumeUSD ?? "0",
            yesProbability: probability ?? priceYes,
            indexedStatus: status,
            mechanism: mechanism,
            runtimeState: nil
        )
    }
}

private struct PolkamarktMarketEdge: Decodable { let node: PolkamarktMarketNode? }
private struct PolkamarktMarketConnection: Decodable { let edges: [PolkamarktMarketEdge] }
private struct PolkamarktMarketsPayload: Decodable { let markets: PolkamarktMarketConnection }
private struct PolkamarktHistoryEdge: Decodable { let node: PolkamarktHistoryPoint? }
private struct PolkamarktHistoryConnection: Decodable { let edges: [PolkamarktHistoryEdge] }
private struct PolkamarktHistoryPayload: Decodable { let marketSnapshots: PolkamarktHistoryConnection }
private struct PolkamarktPositionEdge: Decodable { let node: PolkamarktPosition? }
private struct PolkamarktPositionConnection: Decodable { let edges: [PolkamarktPositionEdge] }
private struct PolkamarktPositionsPayload: Decodable { let accountPositions: PolkamarktPositionConnection }
private struct PolkamarktTradeEdge: Decodable { let node: PolkamarktTrade? }
private struct PolkamarktTradeConnection: Decodable { let edges: [PolkamarktTradeEdge] }
private struct PolkamarktTradesPayload: Decodable { let trades: PolkamarktTradeConnection }

final class PolkamarktIndexerClient {
    private let endpoint: URL
    private let transport: PolkamarktHTTPTransport

    init(endpoint: URL, transport: PolkamarktHTTPTransport = PolkamarktURLSessionTransport()) {
        self.endpoint = endpoint
        self.transport = transport
    }

    func markets(limit: Int = 48) async throws -> [PolkamarktMarket] {
        do {
            return try await requestMarkets(query: Self.latestMarketsQuery, limit: limit)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw error
            }
            try Task.checkCancellation()
            // The deployed indexer schema can lag the UI branch. The legacy
            // retry intentionally omits orderBy as well as new fields, then the
            // shared catalog sorter establishes deterministic client order.
            return try await requestMarkets(query: Self.legacyMarketsQuery, limit: limit)
        }
    }

    func history(marketId: String, limit: Int = 96) async throws -> [PolkamarktHistoryPoint] {
        guard let numericMarketId = Int(marketId) else { return [] }
        let payload: PolkamarktHistoryPayload = try await request(
            query: Self.historyQuery,
            variables: ["marketId": numericMarketId, "limit": limit]
        )
        return payload.marketSnapshots.edges.compactMap(\.node).sorted {
            (BigUInt($0.blockHeight ?? "0", radix: 10) ?? .zero) <
                (BigUInt($1.blockHeight ?? "0", radix: 10) ?? .zero)
        }
    }

    func positions(account: String, limit: Int = 50) async throws -> [PolkamarktPosition] {
        let payload: PolkamarktPositionsPayload = try await request(
            query: Self.positionsQuery,
            variables: ["account": account, "limit": limit]
        )
        return payload.accountPositions.edges.compactMap(\.node)
    }

    func trades(account: String, limit: Int = 50) async throws -> [PolkamarktTrade] {
        let payload: PolkamarktTradesPayload = try await request(
            query: Self.tradesQuery,
            variables: ["account": account, "limit": limit]
        )
        return payload.trades.edges.compactMap(\.node).sorted {
            (BigUInt($0.blockNumber, radix: 10) ?? .zero) >
                (BigUInt($1.blockNumber, radix: 10) ?? .zero)
        }
    }

    private func requestMarkets(query: String, limit: Int) async throws -> [PolkamarktMarket] {
        let payload: PolkamarktMarketsPayload = try await request(
            query: query,
            variables: ["limit": limit]
        )
        return payload.markets.edges.compactMap { $0.node?.market }
    }

    private func request<Payload: Decodable>(
        query: String,
        variables: [String: Any]
    ) async throws -> Payload {
        let body = try JSONSerialization.data(
            withJSONObject: ["query": query, "variables": variables],
            options: []
        )
        let data = try await transport.post(body, to: endpoint)
        let envelope = try JSONDecoder().decode(PolkamarktGraphQLResponse<Payload>.self, from: data)
        if let error = envelope.errors?.first {
            throw PolkamarktServiceError.unavailable(error.message)
        }
        guard let payload = envelope.data else { throw PolkamarktServiceError.invalidResponse }
        return payload
    }

    private static let latestMarketsQuery = """
    query PolkamarktLatestMarkets($limit: Int = 48) {
      markets(first: $limit, orderBy: [VOLUME_USD_DESC]) { edges { node {
        id marketId conditionId creator title description category closeBlock status mechanism
        liquidityUSD volumeUSD probability priceYes dpmCollateral realYesShares realNoShares
        marginalYesPriceBps marginalNoPriceBps impliedYesProbabilityBps impliedNoProbabilityBps
      } } }
    }
    """

    private static let legacyMarketsQuery = """
    query PolkamarktLegacyMarkets($limit: Int = 48) {
      markets(first: $limit) { edges { node {
        id marketId conditionId creator title description category closeBlock status mechanism
        liquidityUSD volumeUSD probability priceYes
      } } }
    }
    """

    private static let historyQuery = """
    query PolkamarktMarketHistory($marketId: Int!, $limit: Int = 96) {
      marketSnapshots(first: $limit, filter: { marketId: { equalTo: $marketId } }) { edges { node {
        id marketId timestamp blockHeight probability priceYes priceNo liquidityUSD volumeUSD status
      } } }
    }
    """

    private static let positionsQuery = """
    query PolkamarktAccountPositions($account: String!, $limit: Int = 50) {
      accountPositions(first: $limit, filter: { account: { equalTo: $account } }) { edges { node {
        id marketId outcome shares netCollateralPaid status
      } } }
    }
    """

    private static let tradesQuery = """
    query PolkamarktAccountTrades($account: String!, $limit: Int = 50) {
      trades(first: $limit, filter: { account: { equalTo: $account } }) { edges { node {
        id marketId side outcome collateral sharesOut fee blockNumber extrinsicHash
      } } }
    }
    """
}
