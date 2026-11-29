import BigInt
import Foundation
import SSFModels
import SSFUtils
import WalletCore

extension PolkaswapAsset {
    init?(id: AssetID) {
        guard let token = Self.allCases.first(where: { $0.assetID == id }) else { return nil }
        self = token
    }

    var currencyID: Data {
        let code: UInt8
        switch self {
        case .xor: code = 0
        case .val: code = 4
        case .pswap: code = 5
        }
        return Data([2, 0, code]) + Data(repeating: 0, count: 29)
    }
}

struct PolkaswapReview {
    let quote: PolkaswapQuote
    let deadline: ContinuousClock.Instant
    let generation: UInt64
}

extension PolkaswapRequest {
    func checkedInput() throws -> BigUInt {
        guard input != output, (1...500).contains(slippageBps), amount.decimals == input.decimals,
              !amount.isZero, amount.units.count <= 39, let value = BigUInt(amount.units), value.bitWidth <= 128 else {
            throw WalletError.unknown("Choose two different assets, a positive amount and slippage between 0.01% and 5%.")
        }
        return value
    }
}

extension SubstrateRuntime {
    func swapBuilder(_ request: PolkaswapRequest, minimum: BigUInt, context: SigningContext) throws -> ExtrinsicBuilder {
        let input = try request.checkedInput()
        guard minimum > 0, minimum.bitWidth <= 128 else { throw WalletError.unknown("Invalid minimum swap output.") }
        let swapAmount = JSON.arrayValue([.stringValue("WithDesiredInput"), .dictionaryValue([
            "desired_amount_in": .stringValue(String(input)), "min_amount_out": .stringValue(String(minimum))
        ])])
        let call = try RuntimeCall(moduleName: "LiquidityProxy", callName: "swap", args: [
            "dex_id": JSON.stringValue("0"),
            "input_asset_id": CurrencyId.soraAsset(id: request.input.currencyID.toHex()).toScaleCompatibleJSON(),
            "output_asset_id": CurrencyId.soraAsset(id: request.output.currencyID.toHex()).toScaleCompatibleJSON(),
            "swap_amount": swapAmount, "selected_source_types": .arrayValue([]),
            "filter_mode": .arrayValue([.stringValue("Disabled"), .null])
        ])
        // Pinned SORA 2 LiquidityProxy.swap (26,0), DEX 0 (u32), two AssetId32 values,
        // WithDesiredInput (0), two u128 balances, empty sources and Disabled (0).
        var bytes = Data([26, 0, 0, 0, 0, 0]) + request.input.currencyID + request.output.currencyID + Data([0])
        for amount in [input, minimum] {
            let bigEndian = amount.serialize()
            bytes.append(contentsOf: bigEndian.reversed())
            bytes.append(Data(repeating: 0, count: 16 - bigEndian.count))
        }
        bytes.append(contentsOf: [0, 0])
        return try adding(call, to: signingBuilder(chainID: .soraMainnet, context: context), expected: bytes)
    }
}

extension NetworkServices: PolkaswapServicing {
    private func outputAmount(_ request: PolkaswapRequest, block: String) async throws -> BigUInt {
        let params: [Any] = [0, request.input.currencyID.toHex(includePrefix: true),
                             request.output.currencyID.toHex(includePrefix: true), request.amount.units,
                             "WithDesiredInput", [String](), "Disabled", block]
        let reply = try await rpc(.soraMainnet, "liquidityProxy_quote", params)
        guard let value = (reply as? [String: Any])?["amount"] as? String,
              let quantity = Self.swapUnits(value), quantity > 0 else {
            throw WalletError.unknown("Polkaswap has no quote for this amount and pair.")
        }
        return quantity
    }

    private static func swapUnits(_ value: String) -> BigUInt? {
        guard value.count <= 39, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let amount = BigUInt(value), amount.bitWidth <= 128 else { return nil }
        return amount
    }

    private struct PreparedSwap {
        let runtime: SubstrateRuntime
        let builder: ExtrinsicBuilder
        let crypto: WalletCore.CryptoType
        let mortality: MortalTransfer
        let fee: BigUInt
    }

    private func prepareSwap(_ request: PolkaswapRequest, sender: String, minimum: BigUInt, block: String) async throws -> PreparedSwap {
        let id = ChainID.soraMainnet
        guard let account = try await store.wallet(request.walletID).account(for: .substrate),
              let prefix = try Catalog.chain(id).prefix else { throw WalletError.unsupportedChain }
        let rt = try await runtime(id, block: block)
        let context = try await signingContext(id, sender: sender, prefix: prefix, block: block)
        let builder = try rt.swapBuilder(request, minimum: minimum, context: context)
        let fee = try await substrateFee(rt, builder: builder, type: account.cryptoType, id: id, block: block)
        return PreparedSwap(runtime: rt, builder: builder, crypto: account.cryptoType,
                            mortality: MortalTransfer(nonce: context.nonce, birth: context.height), fee: fee)
    }

    func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
        _ = try request.checkedInput()
        let generation = await store.generation
        let sender = try await store.address(of: request.walletID, on: .soraMainnet)
        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
        let expiresAt = Date().addingTimeInterval(90)
        let block = try await blockHash(.soraMainnet)
        let output = try await outputAmount(request, block: block)
        // Round the output floor up to the next smallest unit to respect the user's tolerance.
        let minimum = (output * BigUInt(10_000 - request.slippageBps) + 9_999) / 10_000
        let prepared = try await prepareSwap(request, sender: sender, minimum: minimum, block: block)
        let quote = try PolkaswapQuote(id: UUID(), request: request,
                                       expectedOutput: Self.amount(output, decimals: request.output.decimals),
                                       minimumOutput: Self.amount(minimum, decimals: request.output.decimals),
                                       networkFee: Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals),
                                       expiresAt: expiresAt)
        try Task.checkCancellation()
        guard generation == (await store.generation), deadline > .now else { throw Self.reviewAgain }
        swapReviews = swapReviews.filter { $0.value.deadline > .now && $0.value.generation == generation }
        swapReviews[quote.id] = PolkaswapReview(quote: quote, deadline: deadline, generation: generation)
        return quote
    }

    private static var reviewAgain: WalletError { .unknown("Get a fresh Polkaswap quote and review it again.") }

    private func usable(_ asset: PolkaswapAsset, sender: String, block: String) async throws -> BigUInt {
        let value = try await rpc(.soraMainnet, "assets_usableBalance", [sender, asset.currencyID.toHex(includePrefix: true), block])
        guard let digits = (value as? [String: Any])?["balance"] as? String, let result = Self.swapUnits(digits) else {
            throw WalletError.network("Could not read the available " + asset.rawValue + " balance.")
        }
        return result
    }

    func submit(_ quote: PolkaswapQuote, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        let request = quote.request
        let id = ChainID.soraMainnet
        let generation = await store.generation
        guard let review = swapReviews[quote.id], review.quote == quote, review.deadline > .now,
              review.generation == generation, let minimum = BigUInt(quote.minimumOutput.units) else { throw Self.reviewAgain }
        let wallet = try await store.wallet(request.walletID)
        guard !wallet.isWatchOnly else { throw WalletError.watchOnly }
        let sender = try await store.address(of: request.walletID, on: id)
        let slot = id.rawValue + "/" + sender
        let owner = try await store.beginTransfer(slot)
        do {
            if let selected = await selectedNode(for: id), selected.url.scheme != "wss" {
                throw WalletError.network("Select a secure WebSocket node to submit a swap.")
            }
            let block = try await blockHash(id)
            let output = try await outputAmount(request, block: block)
            guard output >= minimum else { throw Self.reviewAgain }
            let prepared = try await prepareSwap(request, sender: sender, minimum: minimum, block: block)
            guard try Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals) <= quote.networkFee else {
                throw WalletError.unknown("The network fee increased. Review a new quote.")
            }
            let funds = try await usable(request.input, sender: sender, block: block)
            let required = try request.checkedInput() + (request.input == .xor ? prepared.fee : 0)
            guard funds >= required else { throw WalletError.unknown("Insufficient " + request.input.rawValue + " for this swap.") }
            if request.input != .xor, try await usable(.xor, sender: sender, block: block) < prepared.fee {
                throw WalletError.unknown("Insufficient XOR to pay the network fee.")
            }
            try Task.checkCancellation()
            guard review.deadline > .now, generation == (await store.generation) else { throw Self.reviewAgain }
            let sig = try await store.sign(prepared.runtime.payload(prepared.builder), walletID: request.walletID,
                                           ecosystem: .substrate, approval: approval)
            let bytes = try prepared.runtime.encode(prepared.builder, crypto: prepared.crypto, signature: sig)
            let hash = try bytes.blake2b32().toHex(includePrefix: true)
            let chain = try Catalog.chain(id)
            let item = try ActivityItem(id: id.rawValue + "/" + hash, walletID: request.walletID, assetID: request.input.assetID,
                                        direction: .swap, counterparty: nil, amount: request.amount,
                                        fee: Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals), timestamp: Date(),
                                        status: .pending, hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash),
                                        title: "Polkaswap " + request.input.rawValue + " → " + request.output.rawValue)
            try Task.checkCancellation()
            guard review.deadline > .now, swapReviews.removeValue(forKey: quote.id) != nil else { throw Self.reviewAgain }
            return try await trackSubmission(bytes, item: item, chain: chain, slot: slot, owner: owner,
                                             mortality: prepared.mortality, approvedGeneration: generation)
        } catch {
            await store.endTransfer(slot, owner: owner)
            throw error
        }
    }
}
