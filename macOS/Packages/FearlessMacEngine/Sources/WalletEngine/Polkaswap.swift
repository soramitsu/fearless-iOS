import BigInt
import Foundation
import SSFModels
import SSFUtils
import WalletCore

struct PolkaswapReview {
    let quote: PolkaswapQuote
    let deadline: ContinuousClock.Instant
    let generation: UInt64
}

extension PolkaswapRequest {
    func checkedInput() throws -> BigUInt {
        guard input.decimals > 0, output.decimals > 0 else {
            throw WalletError.unknown("SORA supports transfers of indivisible tokens, but its liquidity proxy cannot swap them.")
        }
        guard input.id != output.id, (1...500).contains(slippageBps), amount.decimals == input.decimals,
              !amount.isZero, amount.units.count <= 39, let value = BigUInt(amount.units), value.bitWidth <= 128 else {
            throw WalletError.unknown("Choose two different assets, a positive amount and slippage between 0.01% and 5%.")
        }
        return value
    }
}

extension SubstrateRuntime {
    func swapBuilder(_ request: PolkaswapRequest, minimum: BigUInt, dexID: UInt32, context: SigningContext) throws -> ExtrinsicBuilder {
        let input = try request.checkedInput()
        guard minimum > 0, minimum.bitWidth <= 128 else { throw WalletError.unknown("Invalid minimum swap output.") }
        let swapAmount = JSON.arrayValue([.stringValue("WithDesiredInput"), .dictionaryValue([
            "desired_amount_in": .stringValue(String(input)), "min_amount_out": .stringValue(String(minimum))
        ])])
        let call = try RuntimeCall(moduleName: "LiquidityProxy", callName: "swap", args: [
            "dex_id": JSON.stringValue(String(dexID)),
            "input_asset_id": CurrencyId.soraAsset(id: request.input.currencyID.toHex()).toScaleCompatibleJSON(),
            "output_asset_id": CurrencyId.soraAsset(id: request.output.currencyID.toHex()).toScaleCompatibleJSON(),
            "swap_amount": swapAmount, "selected_source_types": .arrayValue([]),
            "filter_mode": .arrayValue([.stringValue("Disabled"), .null])
        ])
        // Pinned SORA 2 LiquidityProxy.swap (26,0), reviewed DEX (u32), two AssetId32 values,
        // WithDesiredInput (0), two u128 balances, empty sources and Disabled (0).
        var dex = dexID.littleEndian
        var bytes = Data([26, 0]) + withUnsafeBytes(of: &dex) { Data($0) } + request.input.currencyID + request.output.currencyID + Data([0])
        for amount in [input, minimum] {
            let bigEndian = amount.serialize()
            bytes.append(contentsOf: bigEndian.reversed())
            bytes.append(Data(repeating: 0, count: 16 - bigEndian.count))
        }
        bytes.append(contentsOf: [0, 0])
        return try adding(call, to: signingBuilder(chainID: .soraMainnet, context: context), expected: bytes)
    }
}

/// One DEX's answer. Only `output` is ever signed for; the rest explains the price.
private struct SwapOutcome {
    let output: BigUInt
    let withoutImpact: BigUInt?
    let fees: [String: BigUInt]?
    let route: [String]
}

extension NetworkServices: PolkaswapServicing {
    private func outcome(_ request: PolkaswapRequest, dexID: UInt32, block: String) async throws -> SwapOutcome? {
        let params: [Any] = [dexID, request.input.currencyID.toHex(includePrefix: true),
                             request.output.currencyID.toHex(includePrefix: true), request.amount.units,
                             "WithDesiredInput", [String](), "Disabled", block]
        let reply = try await rpc(.soraMainnet, "liquidityProxy_quote", params)
        if reply is NSNull { return nil }
        guard let fields = reply as? [String: Any], let value = fields["amount"] as? String, let quantity = Self.swapUnits(value) else {
            throw WalletError.network("Invalid SORA quote response.")
        }
        guard quantity > 0 else { return nil }
        // A node that leaves these out still gives a usable quote.
        var fees: [String: BigUInt]?
        if let listed = fields["fee"] as? [String: String] {
            let amounts = listed.compactMapValues(Self.swapUnits)
            if amounts.count == listed.count { fees = amounts }
        }
        return SwapOutcome(output: quantity, withoutImpact: (fields["amount_without_impact"] as? String).flatMap(Self.swapUnits),
                           fees: fees, route: (fields["route"] as? [String] ?? []).map { $0.lowercased() })
    }

    private func bestQuote(_ request: PolkaswapRequest, block: String) async throws -> (dex: UInt32, outcome: SwapOutcome) {
        guard let ids = try await rpc(.soraMainnet, "dexManager_listDEXIds", [block]) as? [UInt32] else {
            throw WalletError.network("Could not read the SORA DEX list.")
        }
        // Individual DEXes can have no route. Keep successful quotes and compare exact output units.
        return try await withThrowingTaskGroup(of: (UInt32, Result<SwapOutcome?, Error>).self) { group in
            for dex in Set(ids) {
                group.addTask {
                    do { return try await (dex, .success(self.outcome(request, dexID: dex, block: block))) }
                    catch { return (dex, .failure(error)) }
                }
            }
            var best: (dex: UInt32, outcome: SwapOutcome)?
            var failure: Error?
            for try await (dex, result) in group {
                switch result {
                case let .success(outcome?):
                    if best.map({ outcome.output > $0.outcome.output || (outcome.output == $0.outcome.output && dex < $0.dex) }) ?? true {
                        best = (dex, outcome)
                    }
                case let .failure(error): failure = error
                case .success(nil): break
                }
            }
            try Task.checkCancellation()
            if let best { return best }
            if let failure { throw failure }
            throw WalletError.unknown("Polkaswap has no liquidity route for this pair and amount.")
        }
    }

    private func verifyPair(_ request: PolkaswapRequest, at block: String) async throws {
        async let input: Void = verifyAsset(request.input, at: block)
        async let output: Void = verifyAsset(request.output, at: block)
        _ = try await (input, output)
    }

    /// Nil when a fee is in a token the wallet cannot name: part of a fee must not pass for all of it.
    private func liquidityFees(_ fees: [String: BigUInt]?) async throws -> [PolkaswapFee]? {
        guard let fees else { return nil }
        let tokens = Dictionary(await catalogRegistry().tokens.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [PolkaswapFee] = []
        for (id, units) in fees.sorted(by: { $0.key < $1.key }) where units > 0 {
            guard let token = tokens[id.lowercased()] else { return nil }
            result.append(PolkaswapFee(asset: token, amount: try Self.amount(units, decimals: token.decimals)))
        }
        return result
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

    private func prepareSwap(_ request: PolkaswapRequest, sender: String, minimum: BigUInt, dexID: UInt32, block: String) async throws -> PreparedSwap {
        let id = ChainID.soraMainnet
        guard let account = try await store.wallet(request.walletID).account(for: .substrate),
              let prefix = try Catalog.chain(id).prefix else { throw WalletError.unsupportedChain }
        let rt = try await runtime(id, block: block)
        let context = try await signingContext(id, sender: sender, prefix: prefix, block: block)
        let builder = try rt.swapBuilder(request, minimum: minimum, dexID: dexID, context: context)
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
        try await verifyPair(request, at: block)
        let (dexID, outcome) = try await bestQuote(request, block: block)
        let output = outcome.output
        // Round the output floor up to the next smallest unit to respect the user's tolerance.
        let minimum = (output * BigUInt(10_000 - request.slippageBps) + 9_999) / 10_000
        let prepared = try await prepareSwap(request, sender: sender, minimum: minimum, dexID: dexID, block: block)
        let fees = try await liquidityFees(outcome.fees)
        let quote = try PolkaswapQuote(id: UUID(), request: request,
                                       expectedOutput: Self.amount(output, decimals: request.output.decimals),
                                       minimumOutput: Self.amount(minimum, decimals: request.output.decimals),
                                       networkFee: Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals),
                                       expiresAt: expiresAt, dexID: dexID,
                                       outputWithoutImpact: outcome.withoutImpact.map { try Self.amount($0, decimals: request.output.decimals) },
                                       liquidityFees: fees, route: outcome.route)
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
            throw WalletError.network("Could not read the available " + asset.symbol + " balance.")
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
        let slot = try Self.transferSlot(on: id, sender: sender)
        let owner = try await store.beginTransfer(slot)
        do {
            _ = try await settleEarlier(on: id, sender: sender)
            if let selected = await selectedNode(for: id), selected.url.scheme != "wss" {
                throw WalletError.network("Select a secure WebSocket node to submit a swap.")
            }
            let block = try await blockHash(id)
            try await verifyPair(request, at: block)
            guard let current = try await outcome(request, dexID: quote.dexID, block: block), current.output >= minimum else { throw Self.reviewAgain }
            let prepared = try await prepareSwap(request, sender: sender, minimum: minimum, dexID: quote.dexID, block: block)
            guard try Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals) <= quote.networkFee else {
                throw WalletError.unknown("The network fee increased. Review a new quote.")
            }
            let funds = try await usable(request.input, sender: sender, block: block)
            let required = try request.checkedInput() + (request.input.assetID.isNative ? prepared.fee : 0)
            guard funds >= required else { throw WalletError.unknown("Insufficient " + request.input.symbol + " for this swap.") }
            if !request.input.assetID.isNative, try await usable(.xor, sender: sender, block: block) < prepared.fee {
                throw WalletError.unknown("Insufficient XOR to pay the network fee.")
            }
            try Task.checkCancellation()
            guard review.deadline > .now, generation == (await store.generation) else { throw Self.reviewAgain }
            let sig = try await store.sign(prepared.runtime.payload(prepared.builder), walletID: request.walletID,
                                           ecosystem: .substrate, approval: approval)
            let bytes = try prepared.runtime.encode(prepared.builder, crypto: prepared.crypto, signature: sig)
            let hash = try bytes.blake2b32().toHex(includePrefix: true)
            let chain = try Catalog.chain(id)
            let item = try await ActivityItem(id: id.rawValue + "/" + hash, walletID: request.walletID, assetID: request.input.assetID,
                                        direction: .swap, counterparty: nil, amount: request.amount,
                                        fee: Self.amount(prepared.fee, decimals: PolkaswapAsset.xor.decimals), timestamp: store.now,
                                        status: .pending, hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash),
                                        title: "Polkaswap " + request.input.symbol + " → " + request.output.symbol,
                                        assetSymbol: request.input.symbol, swapOutputAssetID: request.output.assetID)
            try Task.checkCancellation()
            guard review.deadline > .now, swapReviews.removeValue(forKey: quote.id) != nil else { throw Self.reviewAgain }
            return try await trackSubmission(bytes, item: item, chain: chain, slot: slot, owner: owner,
                                             signed: SignedSlot(sender: sender), mortality: prepared.mortality, approvedGeneration: generation)
        } catch {
            await store.endTransfer(slot, owner: owner)
            throw error
        }
    }
}
