import BigInt
import Foundation
import SSFCrypto
import SSFModels
import WalletCore

struct PreparedWebsiteTransaction {
    let review: EVMWebsiteTransactionReview
    let wallet: WalletID
    let transaction: EVMTransfer
    let generation: UInt64
    let expires: ContinuousClock.Instant
}

extension NetworkServices: EVMWebsiteTransactionServicing {
    private static let websiteGasBound: BigUInt = 16_777_216
    private static var expiredWebsiteReview: WalletError {
        .transferRejected("The Ethereum transaction review expired or changed. Request a new review.")
    }

    private func websiteFees(_ call: EVMWebsiteCall, chain: Catalog.Network, slot: EVMSlot) async throws -> (cap: BigUInt, priority: BigUInt?) {
        let block = try await rpc(chain.id, "eth_getBlockByNumber", ["latest", false]) as? [String: Any]
        guard let block else { throw WalletError.network("Missing latest Ethereum block.") }
        let base = try block["baseFeePerGas"].map(Self.quantity)
        let modern = call.type == 2 || call.feeCap != nil || call.priority != nil ||
            (call.type == nil && call.gasPrice == nil && base != nil && chain.evmID != 56)
        let cap: BigUInt
        let priority: BigUInt?
        if modern {
            guard let base else { throw WalletError.network("This network did not return an EIP-1559 base fee.") }
            let tip: BigUInt
            if let requested = call.priority {
                tip = requested
            } else {
                let suggested = try await Self.quantity(rpc(chain.id, "eth_maxPriorityFeePerGas"))
                tip = min(suggested, call.feeCap ?? suggested)
            }
            cap = max(call.feeCap ?? (base * 2 + tip), slot.feeCap)
            guard tip <= cap else { throw WalletError.transferRejected("The priority fee exceeds the maximum fee.") }
            priority = min(max(tip, slot.priority), cap)
        } else {
            let price: BigUInt
            if let requested = call.gasPrice { price = requested }
            else { price = try await Self.quantity(rpc(chain.id, "eth_gasPrice")) }
            cap = max(price, slot.feeCap)
            priority = nil
        }
        try EVMTransfer.validatePrice(cap)
        guard cap >= (base ?? 0) else { throw WalletError.transferRejected("The requested fee is below the current base fee.") }
        return (cap, priority)
    }

    private func websiteGas(_ tx: EVMTransfer, chain: ChainID, sender: String, limit: BigUInt?) async throws -> BigUInt {
        func hex(_ value: BigUInt) -> String { "0x" + String(value, radix: 16) }
        var call = ["from": sender, "to": tx.to.toHex(includePrefix: true), "data": tx.input.toHex(includePrefix: true),
                    "value": hex(tx.value)]
        if let tip = tx.priority {
            call["maxPriorityFeePerGas"] = hex(tip)
            call["maxFeePerGas"] = hex(tx.feeCap)
        } else { call["gasPrice"] = hex(tx.feeCap) }
        if let limit {
            guard (21_000...Self.websiteGasBound).contains(limit) else { throw WalletError.transferRejected("Invalid website gas limit.") }
            call["gas"] = hex(limit)
        }
        let estimate = try await Self.quantity(rpc(chain, "eth_estimateGas", [call]))
        guard (21_000...Self.websiteGasBound).contains(estimate) else { throw WalletError.network("Implausible transaction gas estimate.") }
        let gas = limit ?? (tx.input.isEmpty ? estimate : min((estimate * 5 + 3) / 4, Self.websiteGasBound))
        guard gas >= estimate else { throw WalletError.transferRejected("The reviewed gas limit is too low.") }
        return gas
    }

    private func websiteBalance(_ tx: EVMTransfer, chain: ChainID, sender: String) async throws {
        let balance = try await Self.quantity(rpc(chain, "eth_getBalance", [sender, "pending"]))
        guard balance >= tx.cost + tx.value else {
            throw WalletError.transferRejected("Insufficient native balance for the transaction value and maximum fee.")
        }
    }

    public func prepare(fields: [String: String], chainID: ChainID, address: String, walletID: WalletID) async throws -> EVMWebsiteTransactionReview {
        let chain = try Catalog.chain(chainID)
        guard let chainNumber = chain.evmID, let coin = chain.assets.first(where: { $0.key == "native" }) else {
            throw WalletError.unsupportedChain
        }
        let generation = await store.generation
        let owner = try await store.address(of: walletID, on: chainID)
        guard try EVMWebsiteCall.address(address) == EVMWebsiteCall.address(owner) else {
            throw WalletError.transferRejected("The wallet does not own the website account.")
        }
        let call = try EVMWebsiteCall(fields: fields, address: owner, chain: chainNumber)
        let next = try await evmSlot(chainID, sender: owner), nonce = next.nonce
        let (cap, tip) = try await websiteFees(call, chain: chain, slot: next)
        guard nonce < BigUInt(UInt64.max), call.nonce == nil || call.nonce == nonce else {
            throw WalletError.transferRejected("The requested nonce does not match the account’s next transaction.")
        }
        if !call.input.isEmpty {
            let code = try await rpc(chainID, "eth_getCode", [call.to, "latest"]) as? String
            guard let code, try !EVMWebsiteCall.bytes(code).isEmpty else {
                throw WalletError.transferRejected("This transaction calls an address without deployed contract code.")
            }
        }
        var tx = try EVMTransfer(chain: chainNumber, nonce: nonce, gas: 0, feeCap: cap, priority: tip,
                                 to: EVMWebsiteCall.address(call.to), value: call.value, input: call.input)
        tx.gas = try await websiteGas(tx, chain: chainID, sender: owner, limit: call.gas)
        try await websiteBalance(tx, chain: chainID, sender: owner)
        guard generation == (await store.generation) else { throw WalletError.vaultLocked }
        let review = EVMWebsiteTransactionReview(chainID: chainID, from: owner, to: call.to, data: tx.input.toHex(includePrefix: true),
                                                 valueWei: String(tx.value), nonce: String(nonce), gasLimit: String(tx.gas),
                                                 maxFeePerGasWei: String(cap), maxNetworkFeeWei: String(tx.cost), nativeSymbol: coin.symbol,
                                                 maxPriorityFeePerGasWei: tip.map { String($0) }, nativeDecimals: coin.decimals)
        websiteTransactionReviews = websiteTransactionReviews.filter { $0.value.generation == generation && $0.value.expires > .now }
        if websiteTransactionReviews.count >= 64, let oldest = websiteTransactionReviews.min(by: { $0.value.expires < $1.value.expires }) {
            websiteTransactionReviews.removeValue(forKey: oldest.key)
        }
        websiteTransactionReviews[review.id] = PreparedWebsiteTransaction(review: review, wallet: walletID, transaction: tx,
                                                                           generation: generation, expires: .now.advanced(by: .seconds(180)))
        return review
    }

    public func execute(_ review: EVMWebsiteTransactionReview, walletID: WalletID, approval: UserApproval,
                        broadcast: Bool, validate: @escaping @Sendable () async throws -> Void) async throws -> String {
        guard let prepared = websiteTransactionReviews[review.id], prepared.review == review, prepared.wallet == walletID,
              prepared.generation == (await store.generation), prepared.expires > .now else { throw Self.expiredWebsiteReview }
        let tx = prepared.transaction
        let chain = try Catalog.chain(review.chainID)
        let slot = try Self.transferSlot(on: review.chainID, sender: review.from)
        let lease = try await store.beginTransfer(slot)
        var trackingSubmission = false
        do {
            // Also for a sign-only request: the website can submit those bytes itself.
            if let taken = try await settleEarlier(on: chain.id, sender: review.from).evmNonce {
                guard BigUInt(taken) == tx.nonce else { throw Self.expiredWebsiteReview }
            } else {
                let currentNonce = try await Self.quantity(rpc(chain.id, "eth_getTransactionCount", [review.from, "pending"]))
                guard currentNonce == tx.nonce else { throw Self.expiredWebsiteReview }
            }
            _ = try await websiteGas(tx, chain: chain.id, sender: review.from, limit: tx.gas)
            try await websiteBalance(tx, chain: chain.id, sender: review.from)
            let validateRelease: @Sendable () async throws -> Void = { [store] in
                try Task.checkCancellation()
                guard prepared.generation == (await store.generation), prepared.expires > .now else { throw Self.expiredWebsiteReview }
                try await validate()
            }
            try await validateRelease()
            let signature = try await store.sign(tx.encode(), walletID: walletID, ecosystem: .evm, approval: approval)
            try await validateRelease()
            // A caller may deliver the same request again while this one awaits node acceptance.
            guard websiteTransactionReviews.removeValue(forKey: review.id) != nil else { throw Self.expiredWebsiteReview }
            let bytes = try tx.encode(signature: signature)
            if !broadcast {
                await store.endTransfer(slot, owner: lease)
                return bytes.toHex(includePrefix: true)
            }
            let hash = try bytes.keccak256().toHex(includePrefix: true)
            let item = try await ActivityItem(id: chain.id.rawValue + "/" + hash, walletID: walletID, assetID: .native(chain.id),
                                        direction: .outgoing, counterparty: review.to, amount: Self.amount(tx.value, decimals: review.nativeDecimals),
                                        fee: Self.amount(tx.cost, decimals: review.nativeDecimals), timestamp: store.now, status: .pending,
                                        hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash), title: tx.input.isEmpty ? nil : "Contract interaction")
            let updates = try await trackSubmission(bytes, item: item, chain: chain, slot: slot, owner: lease,
                                                    signed: SignedSlot(sender: review.from, evmNonce: UInt64(exactly: tx.nonce)),
                                                    approvedGeneration: prepared.generation, beforeWrite: validateRelease)
            trackingSubmission = true
            for try await update in updates {
                switch update {
                case let .broadcast(accepted, _): return accepted
                case let .outcomeUnknown(reason): throw WalletError.network(reason + " " + hash)
                case let .failed(reason): throw WalletError.transferRejected(reason)
                default: continue
                }
            }
            throw WalletError.network("Submission status unknown. Check the explorer using " + hash)
        } catch {
            if !trackingSubmission { await store.endTransfer(slot, owner: lease) }
            throw error
        }
    }
}
