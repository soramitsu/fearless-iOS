import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

struct PolkamarktRuntimeCapabilities: Equatable {
    let palletAvailable: Bool
    let storage: Set<String>
    let rpc: Set<String>
    let calls: Set<String>
    let claimablePayoutFieldAvailable: Bool

    private func normalized(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "polkamarkt", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    func hasStorage(_ name: String) -> Bool {
        storage.contains { normalized($0) == normalized(name) }
    }

    func hasRPC(_ name: String) -> Bool {
        rpc.contains { normalized($0) == normalized(name) }
    }

    func hasCall(_ name: String) -> Bool {
        calls.contains { normalized($0) == normalized(name) }
    }

    var canBrowseRuntime: Bool {
        palletAvailable && hasStorage("markets") && hasStorage("conditions")
    }

    var canTrade: Bool {
        palletAvailable &&
            hasRPC("quoteBuy") && hasRPC("quoteSell") && hasRPC("marketState") &&
            hasCall("buy") && hasCall("sell")
    }

    var canReadClaims: Bool { hasRPC("claimable") }
    var canClaimTrader: Bool { canReadClaims && hasCall("claimMarket") }
    var canClaimCreator: Bool { canReadClaims && hasCall("claimCreatorFees") }

    var tradingUnavailableReason: String? {
        guard !canTrade else { return nil }
        if !palletAvailable { return "The connected SORA runtime does not expose the Polkamarkt pallet." }
        if !hasRPC("marketState") { return "Market state RPC is unavailable; browse and history remain available." }
        return "Required Polkamarkt quote or trade capabilities are unavailable on this runtime."
    }

    func resolvedCallName(_ requested: String) -> String? {
        calls.first { normalized($0) == normalized(requested) }
    }
}

enum PolkamarktCapabilityNegotiator {
    static func negotiate(chain: ChainModel, rpcClient: PolkamarktRPCClient?) async -> PolkamarktRuntimeCapabilities {
        var storage = Set<String>()
        var calls = Set<String>()
        var palletAvailable = false

        if let runtimeService = ChainRegistryFacade.sharedRegistry.getRuntimeProvider(for: chain.chainId),
           let factory = try? await runtimeService.fetchCoderFactory(),
           let module = factory.metadata.modules.first(where: { $0.name.lowercased() == "polkamarkt" }) {
            palletAvailable = true
            ["Markets", "Conditions", "MarketState"].forEach { item in
                if factory.metadata.getStorageMetadata(in: module.name, storageName: item) != nil {
                    storage.insert(item)
                }
            }
            if let metadataCalls = try? module.calls(using: factory.metadata.schemaResolver) {
                calls.formUnion(metadataCalls.map(\.name))
            }
        }

        let rpc: Set<String>
        if let rpcClient {
            rpc = (try? await rpcClient.methods()) ?? []
        } else {
            rpc = []
        }
        return PolkamarktRuntimeCapabilities(
            palletAvailable: palletAvailable,
            storage: storage,
            rpc: rpc,
            calls: calls,
            claimablePayoutFieldAvailable: true
        )
    }
}

enum PolkamarktMutation {
    case buy(marketId: String, outcome: PolkamarktOutcome, collateralIn: String, minSharesOut: String)
    case sell(marketId: String, outcome: PolkamarktOutcome, sharesIn: String, minCollateralOut: String)
    case claimTrader(marketId: String)
    case claimCreator(marketId: String)

    var authorizationFields: [String] {
        switch self {
        case let .buy(id, outcome, amount, minimum): return ["buy", id, outcome.rawValue, amount, minimum]
        case let .sell(id, outcome, amount, minimum): return ["sell", id, outcome.rawValue, amount, minimum]
        case let .claimTrader(id): return ["claimTrader", id]
        case let .claimCreator(id): return ["claimCreator", id]
        }
    }

    var requiredCollateral: BigUInt? {
        guard case let .buy(_, _, collateralIn, _) = self else { return nil }
        return BigUInt(collateralIn, radix: 10)
    }

    var marketId: String {
        switch self {
        case let .buy(marketId, _, _, _),
             let .sell(marketId, _, _, _),
             let .claimTrader(marketId),
             let .claimCreator(marketId):
            return marketId
        }
    }
}

enum PolkamarktSubmissionError: LocalizedError, Equatable {
    case runtimeUnavailable
    case signerUnavailable
    case selectedWalletChanged
    case marketUnavailable
    case marketClosed
    case quoteMismatch
    case collateralFeeMismatch
    case insufficientShares
    case claimUnavailable
    case balanceUnavailable
    case insufficientCollateral
    case insufficientFee

    var errorDescription: String? {
        switch self {
        case .runtimeUnavailable:
            return "The authoritative SORA Polkamarkt runtime is unavailable."
        case .signerUnavailable:
            return "A local SORA signing key is required. Watch-only and unsupported external signing cannot submit this action."
        case .selectedWalletChanged:
            return "The selected wallet changed. Review the Polkamarkt action again."
        case .marketUnavailable:
            return "The market is unavailable in the current SORA runtime."
        case .marketClosed:
            return "The market is not open at the current SORA block."
        case .quoteMismatch:
            return "The fresh runtime quote no longer matches this request. Request a new quote."
        case .collateralFeeMismatch:
            return "The runtime quote returned inconsistent KUSD collateral or market-fee values."
        case .insufficientShares:
            return "The authoritative runtime position has insufficient outcome shares for this sale."
        case .claimUnavailable:
            return "The authoritative runtime reports no valid claim for this account and market."
        case .balanceUnavailable:
            return "The exact KUSD or XOR balance is unavailable. Refresh SORA before submitting."
        case .insufficientCollateral:
            return "The current spendable KUSD balance is insufficient for this purchase."
        case .insufficientFee:
            return "The current spendable XOR balance is insufficient for the exact network fee."
        }
    }
}

enum PolkamarktMutationQuoteValidator {
    static func validateBuy(
        marketId: String,
        outcome: PolkamarktOutcome,
        collateralIn: String,
        minSharesOut: String,
        quote: PolkamarktBuyQuote
    ) throws {
        guard nonnegative(marketId) != nil,
              let collateral = positive(collateralIn),
              let minimum = positive(minSharesOut),
              quote.marketId == marketId,
              PolkamarktOutcome(caseInsensitive: quote.outcome) == outcome,
              quote.collateralIn == collateralIn,
              let quoteCollateral = positive(quote.collateralIn),
              let marketFee = nonnegative(quote.feeAmount),
              let pricingCollateral = positive(quote.pricingCollateral),
              let sharesOut = positive(quote.sharesOut),
              collateral == quoteCollateral,
              minimum <= sharesOut,
              minimum >= sharesOut * 99 / 100 else {
            throw PolkamarktSubmissionError.quoteMismatch
        }
        guard pricingCollateral + marketFee == collateral else {
            throw PolkamarktSubmissionError.collateralFeeMismatch
        }
    }

    static func validateSell(
        marketId: String,
        outcome: PolkamarktOutcome,
        sharesIn: String,
        minCollateralOut: String,
        quote: PolkamarktSellQuote
    ) throws {
        guard nonnegative(marketId) != nil,
              let shares = positive(sharesIn),
              let minimum = positive(minCollateralOut),
              quote.marketId == marketId,
              PolkamarktOutcome(caseInsensitive: quote.outcome) == outcome,
              quote.sharesIn == sharesIn,
              let quoteShares = positive(quote.sharesIn),
              let gross = positive(quote.grossCollateralOut),
              let marketFee = nonnegative(quote.feeAmount),
              let collateralOut = positive(quote.collateralOut),
              shares == quoteShares,
              minimum <= collateralOut,
              minimum >= collateralOut * 99 / 100 else {
            throw PolkamarktSubmissionError.quoteMismatch
        }
        guard gross >= marketFee, gross - marketFee == collateralOut else {
            throw PolkamarktSubmissionError.collateralFeeMismatch
        }
    }

    private static func positive(_ value: String) -> BigUInt? {
        guard let value = BigUInt(value, radix: 10), value > .zero else { return nil }
        return value
    }

    private static func nonnegative(_ value: String) -> BigUInt? {
        BigUInt(value, radix: 10)
    }
}

struct PolkamarktBuyCall: Codable {
    let marketId: String
    let outcome: String
    let collateralIn: String
    let minSharesOut: String

    enum CodingKeys: String, CodingKey {
        case marketId = "market_id"
        case outcome
        case collateralIn = "collateral_in"
        case minSharesOut = "min_shares_out"
    }
}

struct PolkamarktSellCall: Codable {
    let marketId: String
    let outcome: String
    let sharesIn: String
    let minCollateralOut: String

    enum CodingKeys: String, CodingKey {
        case marketId = "market_id"
        case outcome
        case sharesIn = "shares_in"
        case minCollateralOut = "min_collateral_out"
    }
}

struct PolkamarktMarketActionCall: Codable {
    let marketId: String

    enum CodingKeys: String, CodingKey {
        case marketId = "market_id"
    }
}

protocol PolkamarktMutationCallBuilding {
    func builder(
        for mutation: PolkamarktMutation,
        capabilities: PolkamarktRuntimeCapabilities
    ) throws -> ExtrinsicBuilderClosure
}

struct PolkamarktMutationCallBuilder: PolkamarktMutationCallBuilding {
    private let moduleName = "Polkamarkt"

    func builder(
        for mutation: PolkamarktMutation,
        capabilities: PolkamarktRuntimeCapabilities
    ) throws -> ExtrinsicBuilderClosure {
        switch mutation {
        case let .buy(marketId, outcome, collateralIn, minSharesOut):
            guard capabilities.canTrade,
                  let callName = capabilities.resolvedCallName("buy") else {
                throw PolkamarktServiceError.unavailable(
                    capabilities.tradingUnavailableReason ?? "Buy is unavailable."
                )
            }
            let call = RuntimeCall(
                moduleName: moduleName,
                callName: callName,
                args: PolkamarktBuyCall(
                    marketId: marketId,
                    outcome: outcome.rawValue,
                    collateralIn: collateralIn,
                    minSharesOut: minSharesOut
                )
            )
            return { try $0.adding(call: call) }
        case let .sell(marketId, outcome, sharesIn, minCollateralOut):
            guard capabilities.canTrade,
                  let callName = capabilities.resolvedCallName("sell") else {
                throw PolkamarktServiceError.unavailable(
                    capabilities.tradingUnavailableReason ?? "Sell is unavailable."
                )
            }
            let call = RuntimeCall(
                moduleName: moduleName,
                callName: callName,
                args: PolkamarktSellCall(
                    marketId: marketId,
                    outcome: outcome.rawValue,
                    sharesIn: sharesIn,
                    minCollateralOut: minCollateralOut
                )
            )
            return { try $0.adding(call: call) }
        case let .claimTrader(marketId):
            guard capabilities.canClaimTrader,
                  let callName = capabilities.resolvedCallName("claimMarket") else {
                throw PolkamarktServiceError.unavailable("Trader claim is unavailable on this runtime.")
            }
            let call = RuntimeCall(
                moduleName: moduleName,
                callName: callName,
                args: PolkamarktMarketActionCall(marketId: marketId)
            )
            return { try $0.adding(call: call) }
        case let .claimCreator(marketId):
            guard capabilities.canClaimCreator,
                  let callName = capabilities.resolvedCallName("claimCreatorFees") else {
                throw PolkamarktServiceError.unavailable("Creator claim is unavailable on this runtime.")
            }
            let call = RuntimeCall(
                moduleName: moduleName,
                callName: callName,
                args: PolkamarktMarketActionCall(marketId: marketId)
            )
            return { try $0.adding(call: call) }
        }
    }
}

protocol PolkamarktMutationExtrinsicExecuting: AnyObject {
    func estimateFee(_ builder: @escaping ExtrinsicBuilderClosure) async throws -> RuntimeDispatchInfo
    func submit(_ builder: @escaping ExtrinsicBuilderClosure) async throws -> String
}

final class PolkamarktMutationExtrinsicExecutor: PolkamarktMutationExtrinsicExecuting {
    private let service: ExtrinsicServiceProtocol
    private let signer: SigningWrapperProtocol?

    init(service: ExtrinsicServiceProtocol, signer: SigningWrapperProtocol? = nil) {
        self.service = service
        self.signer = signer
    }

    func estimateFee(_ builder: @escaping ExtrinsicBuilderClosure) async throws -> RuntimeDispatchInfo {
        try await withCheckedThrowingContinuation { continuation in
            service.estimateFee(builder, runningIn: .main) { continuation.resume(with: $0) }
        }
    }

    func submit(_ builder: @escaping ExtrinsicBuilderClosure) async throws -> String {
        guard let signer, signer.mutationAuthorization != nil else { throw MutationAuthorizationError.denied }
        return try await withCheckedThrowingContinuation { continuation in
            service.submit(builder, signer: signer, runningIn: .main) { continuation.resume(with: $0) }
        }
    }
}

struct PolkamarktAuthorizedSubmission {
    let builder: ExtrinsicBuilderClosure
    let executor: PolkamarktMutationExtrinsicExecuting
    let finalGuard: () throws -> Void
}

protocol PolkamarktMutationSubmissionAuthorizing {
    func authorize(_ mutation: PolkamarktMutation) async throws -> PolkamarktAuthorizedSubmission
}

final class PolkamarktMutationSubmissionAuthorizer: PolkamarktMutationSubmissionAuthorizing {
    private let expectedWalletId: MetaAccountId
    private let chainId: ChainModel.Id
    private let callBuilder: PolkamarktMutationCallBuilding
    private let chainRegistry: ChainRegistryProtocol
    private let settings: SettingsManagerProtocol
    private let keystore: KeystoreProtocol
    private let selectedWallet: () -> MetaAccountModel?

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        callBuilder: PolkamarktMutationCallBuilding,
        chainRegistry: ChainRegistryProtocol = ChainRegistryFacade.sharedRegistry,
        settings: SettingsManagerProtocol = SettingsManager.shared,
        keystore: KeystoreProtocol = Keychain(),
        selectedWallet: @escaping () -> MetaAccountModel? = { SelectedWalletSettings.shared.value }
    ) {
        expectedWalletId = wallet.metaId
        chainId = chain.chainId
        self.callBuilder = callBuilder
        self.chainRegistry = chainRegistry
        self.settings = settings
        self.keystore = keystore
        self.selectedWallet = selectedWallet
    }

    func authorize(_ mutation: PolkamarktMutation) async throws -> PolkamarktAuthorizedSubmission {
        try validatePolicyAndWallet()
        let context = try await makeFreshContext()
        try await validateMutation(mutation, context: context)
        let builder = try callBuilder.builder(
            for: mutation,
            capabilities: context.capabilities
        )
        let dispatchInfo = try await context.executor.estimateFee(builder)
        guard let requiredFee = BigUInt(dispatchInfo.fee, radix: 10),
              requiredFee > .zero else {
            throw PolkamarktSubmissionError.runtimeUnavailable
        }

        let balances = await PolkamarktAccountCapabilityProvider(
            wallet: context.wallet,
            chain: context.chain
        ).accountCapability()
        guard balances.collateralAssetKey != nil,
              balances.feeAssetKey != nil,
              balances.feeSpendable != nil else {
            throw PolkamarktSubmissionError.balanceUnavailable
        }
        if let collateral = mutation.requiredCollateral {
            guard let available = balances.collateralSpendable else {
                throw PolkamarktSubmissionError.balanceUnavailable
            }
            guard available >= collateral else {
                throw PolkamarktSubmissionError.insufficientCollateral
            }
        }
        guard let feeBalance = balances.feeSpendable,
              feeBalance >= requiredFee else {
            throw PolkamarktSubmissionError.insufficientFee
        }

        try validateCurrentContext(context)
        // Re-read runtime market status, quote/position or claim after fee and
        // balance work so caller-built mutations cannot bypass the final state.
        try await validateMutation(mutation, context: context)
        try validateCurrentContext(context)
        let intent = try MutationIntentDigest.make([
            MutationCapability.polkamarkt.rawValue, context.wallet.metaId, context.chain.chainId,
            context.account.accountId.toHex(), context.account.publicKey.toHex(),
            String(context.account.cryptoType.rawValue), String(context.runtimeSpecVersion),
            PolkamarktConstants.collateralAssetId, PolkamarktConstants.feeAssetId, requiredFee.description
        ] + mutation.authorizationFields)
        let authorization = try MultiChainFeaturePolicy.authorization(for: .polkamarkt, intentSha256: intent) {
            try self.validateCurrentContext(context, checkPolicy: false)
        }
        let signer = SigningWrapper(
            keystore: keystore,
            metaId: context.wallet.metaId,
            accountResponse: context.account,
            mutationAuthorization: authorization
        )
        return PolkamarktAuthorizedSubmission(
            builder: builder,
            executor: PolkamarktMutationExtrinsicExecutor(service: context.service, signer: signer),
            finalGuard: { [weak self] in
                guard let self else { throw PolkamarktSubmissionError.runtimeUnavailable }
                try self.validateCurrentContext(context)
            }
        )
    }

    private struct Context {
        let wallet: MetaAccountModel
        let chain: ChainModel
        let account: ChainAccountResponse
        let runtime: RuntimeProviderProtocol
        let connection: JSONRPCEngine
        let runtimeSpecVersion: UInt32
        let address: String
        let rpc: PolkamarktRPCClient
        let catalog: PolkamarktRuntimeCatalogProviding
        let capabilities: PolkamarktRuntimeCapabilities
        let service: ExtrinsicServiceProtocol
        let executor: PolkamarktMutationExtrinsicExecuting
    }

    private func makeFreshContext() async throws -> Context {
        guard chainId == PolkamarktConstants.soraChainId,
              let wallet = selectedWallet(),
              wallet.metaId == expectedWalletId,
              let chain = chainRegistry.getChain(for: chainId),
              !chain.disabled,
              !chain.isTestnet,
              let runtime = chainRegistry.getRuntimeProvider(for: chainId),
              let snapshot = runtime.snapshot,
              let connection = chainRegistry.getConnection(for: chainId),
              let rpcURL = PolkamarktEndpointResolver.rpcHTTPURL(for: chain),
              let catalog = PolkamarktRuntimeStorageCatalogProvider(chain: chain) else {
            if selectedWallet()?.metaId != expectedWalletId {
                throw PolkamarktSubmissionError.selectedWalletChanged
            }
            throw PolkamarktSubmissionError.runtimeUnavailable
        }
        let account = try validateSigningAccount(wallet: wallet, on: chain)
        guard let address = account.toAddress() else {
            throw PolkamarktSubmissionError.signerUnavailable
        }
        let rpc = PolkamarktRPCClient(endpoint: rpcURL)
        let capabilities = await PolkamarktCapabilityNegotiator.negotiate(
            chain: chain,
            rpcClient: rpc
        )
        let extrinsic = ExtrinsicService(
            accountId: account.accountId,
            chainFormat: chain.chainFormat,
            cryptoType: account.cryptoType,
            runtimeRegistry: runtime,
            engine: connection,
            expectedGenesisHash: chain.chainId,
            operationManager: OperationManagerFacade.sharedManager
        )
        return Context(
            wallet: wallet,
            chain: chain,
            account: account,
            runtime: runtime,
            connection: connection,
            runtimeSpecVersion: snapshot.specVersion,
            address: address,
            rpc: rpc,
            catalog: catalog,
            capabilities: capabilities,
            service: extrinsic,
            executor: PolkamarktMutationExtrinsicExecutor(service: extrinsic)
        )
    }

    private func validateMutation(_ mutation: PolkamarktMutation, context: Context) async throws {
        guard BigUInt(mutation.marketId, radix: 10) != nil else {
            throw PolkamarktSubmissionError.marketUnavailable
        }
        let runtimeMarkets = try await context.catalog.markets()
        let entries = runtimeMarkets.filter {
            $0.marketId == mutation.marketId
        }
        guard entries.count == 1, let market = entries.first else {
            throw PolkamarktSubmissionError.marketUnavailable
        }
        let status = market.status?.lowercased() ?? ""

        switch mutation {
        case let .buy(marketId, outcome, collateralIn, minSharesOut):
            try await validateOpenMarket(market, status: status, context: context)
            let quote = try await context.rpc.quoteBuy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: collateralIn
            )
            try PolkamarktMutationQuoteValidator.validateBuy(
                marketId: marketId,
                outcome: outcome,
                collateralIn: collateralIn,
                minSharesOut: minSharesOut,
                quote: quote
            )
        case let .sell(marketId, outcome, sharesIn, minCollateralOut):
            try await validateOpenMarket(market, status: status, context: context)
            let quote = try await context.rpc.quoteSell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: sharesIn
            )
            try PolkamarktMutationQuoteValidator.validateSell(
                marketId: marketId,
                outcome: outcome,
                sharesIn: sharesIn,
                minCollateralOut: minCollateralOut,
                quote: quote
            )
            let position = try await context.rpc.claimable(
                account: context.address,
                marketId: marketId
            )
            guard position.marketId == marketId,
                  position.account == context.address,
                  !position.status.lowercased().contains("resolv"),
                  !position.status.lowercased().contains("cancel"),
                  let held = BigUInt(
                      outcome == .yes ? position.yesShares : position.noShares,
                      radix: 10
                  ),
                  let requested = BigUInt(sharesIn, radix: 10),
                  requested > .zero,
                  held >= requested else {
                throw PolkamarktSubmissionError.insufficientShares
            }
        case let .claimTrader(marketId):
            guard status == "resolved" else {
                throw PolkamarktSubmissionError.claimUnavailable
            }
            let claim = try await context.rpc.claimable(
                account: context.address,
                marketId: marketId
            )
            guard claim.marketId == marketId,
                  claim.account == context.address,
                  claim.status.lowercased() == "resolved",
                  (BigUInt(claim.effectiveTraderPayout, radix: 10) ?? .zero) > .zero else {
                throw PolkamarktSubmissionError.claimUnavailable
            }
        case let .claimCreator(marketId):
            guard status == "resolved" else {
                throw PolkamarktSubmissionError.claimUnavailable
            }
            let claim = try await context.rpc.claimable(
                account: context.address,
                marketId: marketId
            )
            guard claim.marketId == marketId,
                  claim.account == context.address,
                  claim.status.lowercased() == "resolved",
                  claim.isCreator,
                  market.creator == context.address,
                  (BigUInt(claim.creatorFees, radix: 10) ?? .zero) > .zero else {
                throw PolkamarktSubmissionError.claimUnavailable
            }
        }
    }

    private func validateOpenMarket(
        _ market: PolkamarktRuntimeMarketEntry,
        status: String,
        context: Context
    ) async throws {
        guard status == "open",
              let close = market.closeBlock.flatMap({ BigUInt($0, radix: 10) }),
              let current = BigUInt(try await context.rpc.currentBlock(), radix: 10),
              current < close else {
            throw PolkamarktSubmissionError.marketClosed
        }
        let state = try await context.rpc.marketState(marketId: market.marketId)
        guard state.marketId == market.marketId else {
            throw PolkamarktSubmissionError.marketUnavailable
        }
    }

    private func validatePolicies(checkMutationPolicy: Bool = true) throws {
        if checkMutationPolicy, !MultiChainFeaturePolicy.current.polkamarktMutationsEnabled {
            throw PolkamarktServiceError.actionsPaused
        }
        guard PolkaswapDisclaimerPolicy.isAccepted(in: settings) else {
            throw PolkamarktServiceError.unavailable(
                "Read and accept the current Polkaswap disclaimer before submitting a Polkamarkt transaction on SORA."
            )
        }
    }

    private func validatePolicyAndWallet() throws {
        try validatePolicies()
        guard selectedWallet()?.metaId == expectedWalletId else {
            throw PolkamarktSubmissionError.selectedWalletChanged
        }
    }

    private func validateCurrentContext(_ context: Context, checkPolicy: Bool = true) throws {
        try validatePolicies(checkMutationPolicy: checkPolicy)
        guard let wallet = selectedWallet(),
              wallet.metaId == context.wallet.metaId,
              let chain = chainRegistry.getChainForMutationAuthorization(for: chainId),
              chain == context.chain,
              !chain.disabled,
              !chain.isTestnet,
              let runtime = chainRegistry.getRuntimeProvider(for: chainId),
              ObjectIdentifier(runtime) == ObjectIdentifier(context.runtime),
              (runtime as? RuntimeProvider)?.mutationAuthorizationSpecVersion == context.runtimeSpecVersion,
              let connection = chainRegistry.getConnection(for: chainId),
              ObjectIdentifier(connection) == ObjectIdentifier(context.connection) else {
            throw PolkamarktSubmissionError.runtimeUnavailable
        }
        _ = try validateSigningAccount(wallet: wallet, on: chain, expected: context.account)
    }

    private func validateSigningAccount(
        wallet: MetaAccountModel,
        on chain: ChainModel,
        expected: ChainAccountResponse? = nil
    ) throws -> ChainAccountResponse {
        guard let account = wallet.fetch(for: chain.accountRequest()),
              expected.map({
                  $0.chainId == account.chainId &&
                      $0.walletId == account.walletId &&
                      $0.isChainAccount == account.isChainAccount &&
                      $0.accountId == account.accountId &&
                      $0.publicKey == account.publicKey &&
                      $0.cryptoType == account.cryptoType
              }) ?? true else {
            throw PolkamarktSubmissionError.signerUnavailable
        }
        let accountId = account.isChainAccount ? account.accountId : nil
        let tag = chain.keystoreTag(metaId: wallet.metaId, accountId: accountId)
        guard (try? keystore.checkKey(for: tag)) == true else {
            throw PolkamarktSubmissionError.signerUnavailable
        }
        return account
    }
}

final class PolkamarktMutationService {
    private let initialCapabilities: PolkamarktRuntimeCapabilities
    private let callBuilder: PolkamarktMutationCallBuilding
    private let submissionAuthorizer: PolkamarktMutationSubmissionAuthorizing
    private let initialExecutor: PolkamarktMutationExtrinsicExecuting
    private let mutationsEnabled: () -> Bool
    private let disclaimerAccepted: () -> Bool

    init?(
        wallet: MetaAccountModel,
        chain: ChainModel,
        capabilities: PolkamarktRuntimeCapabilities
    ) {
        let registry = ChainRegistryFacade.sharedRegistry
        guard let account = wallet.fetch(for: chain.accountRequest()),
              let runtimeService = registry.getRuntimeProvider(for: chain.chainId),
              let connection = registry.getConnection(for: chain.chainId) else {
            return nil
        }

        let accountId = account.isChainAccount ? account.accountId : nil
        let tag = KeystoreTagV2.substrateSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)
        guard (try? Keychain().checkKey(for: tag)) == true else { return nil }

        let signer = SigningWrapper(
            keystore: Keychain(),
            metaId: wallet.metaId,
            accountResponse: account
        )
        let extrinsicService = ExtrinsicService(
            accountId: account.accountId,
            chainFormat: chain.chainFormat,
            cryptoType: account.cryptoType,
            runtimeRegistry: runtimeService,
            engine: connection,
            expectedGenesisHash: chain.chainId,
            operationManager: OperationManagerFacade.sharedManager
        )
        let callBuilder = PolkamarktMutationCallBuilder()
        initialCapabilities = capabilities
        self.callBuilder = callBuilder
        initialExecutor = PolkamarktMutationExtrinsicExecutor(
            service: extrinsicService,
            signer: signer
        )
        submissionAuthorizer = PolkamarktMutationSubmissionAuthorizer(
            wallet: wallet,
            chain: chain,
            callBuilder: callBuilder
        )
        mutationsEnabled = { MultiChainFeaturePolicy.current.polkamarktMutationsEnabled }
        disclaimerAccepted = { PolkaswapDisclaimerPolicy.isAccepted() }
    }

    init(
        initialCapabilities: PolkamarktRuntimeCapabilities,
        callBuilder: PolkamarktMutationCallBuilding,
        submissionAuthorizer: PolkamarktMutationSubmissionAuthorizing,
        initialExecutor: PolkamarktMutationExtrinsicExecuting,
        mutationsEnabled: @escaping () -> Bool,
        disclaimerAccepted: @escaping () -> Bool
    ) {
        self.initialCapabilities = initialCapabilities
        self.callBuilder = callBuilder
        self.submissionAuthorizer = submissionAuthorizer
        self.initialExecutor = initialExecutor
        self.mutationsEnabled = mutationsEnabled
        self.disclaimerAccepted = disclaimerAccepted
    }

    func submit(_ mutation: PolkamarktMutation) async throws -> String {
        guard mutationsEnabled() else {
            throw PolkamarktServiceError.actionsPaused
        }
        guard disclaimerAccepted() else {
            throw PolkamarktServiceError.unavailable(
                "Read and accept the current Polkaswap disclaimer before submitting a Polkamarkt transaction on SORA."
            )
        }

        let authorized = try await submissionAuthorizer.authorize(mutation)
        guard mutationsEnabled() else {
            throw PolkamarktServiceError.actionsPaused
        }
        guard disclaimerAccepted() else {
            throw PolkamarktServiceError.unavailable(
                "The current Polkaswap disclaimer has not been accepted."
            )
        }
        // All asynchronous market, quote, balance and fee checks have
        // completed. This synchronous object/spec/account check is the final
        // statement before invoking the fresh authorized executor.
        try authorized.finalGuard()
        return try await authorized.executor.submit(authorized.builder)
    }

    func estimateFee(for mutation: PolkamarktMutation) async throws -> RuntimeDispatchInfo {
        let builder = try callBuilder.builder(
            for: mutation,
            capabilities: initialCapabilities
        )
        return try await initialExecutor.estimateFee(builder)
    }
}
