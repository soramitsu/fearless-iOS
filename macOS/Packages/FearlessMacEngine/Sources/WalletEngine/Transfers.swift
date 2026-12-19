import BigInt
import Foundation
import IrohaCrypto
import SSFCrypto
import SSFModels
import SSFUtils
import WalletCore

/// Fee withdrawal must succeed before the call executes, even for an allow-death transfer.
struct TransferCapacity {
    let maximum: BigUInt
    let insufficientFee: Bool
    init(balance: Funds, native: Funds, fee: BigUInt, request: TransferRequest, preserveAsset: Bool) {
        let nativeAmount = request.assetID.isNative ? BigUInt(request.amount.units) ?? 0 : 0
        let nativeCost = request.assetID.isNative ? fee : 0
        let transferable = preserveAsset ? balance.preserved : balance.transferable
        let canWithdrawFee = native.preserved >= fee
        maximum = canWithdrawFee && transferable >= nativeCost ? transferable - nativeCost : 0
        insufficientFee = !canWithdrawFee ||
            (native.transferable >= nativeAmount && native.transferable - nativeAmount < fee)
    }
}

enum Quote {
    case substrate(SubstrateRuntime, ExtrinsicBuilder, WalletCore.CryptoType, BigUInt, MortalTransfer)
    case evm(EVMTransfer)
    case solana(message: Data, fee: UInt64, validity: SolanaBlockhashValidity)
    case bitcoin(BitcoinQuote)
    case ton(TonPayment)
    case iroha(ReviewedXorPayment)
    var accountDeposit: UInt64? {
        if case let .solana(_, _, validity) = self { return validity.accountDeposit }
        return nil
    }
    var cost: BigUInt {
        switch self {
        case let .substrate(_, _, _, fee, _): return fee
        case let .evm(tx): return tx.cost
        case let .solana(_, fee, _): return BigUInt(fee)
        case let .ton(payment): return BigUInt(payment.fee.units) ?? 0
        case .iroha: return BigUInt(NativeXorTransfer.feeUnits)
        case let .bitcoin(tx): return BigUInt(tx.selection.feeSats)
        }
    }
}

struct FeeReview {
    let id = UUID()
    let quote: Quote
    let expires: ContinuousClock.Instant
}

extension NetworkServices: TransferServicing {
    func validateRecipient(_ address: String, on chainID: ChainID) -> RecipientValidation {
        guard let chain = try? Catalog.chain(chainID) else { return .invalid(reason: "Unknown network.") }
        if let network = chain.iroha, !network.walletSendEnabled {
            return .invalid(reason: "Direct transfers are unavailable on this network.")
        }
        if chain.ecosystem == .bitcoin { return Self.validateBitcoinRecipient(address) }
        return WalletKeys.validate(address, on: chain)
    }

    private func substrateQuote(
        _ req: TransferRequest,
        chain: Catalog.Network,
        sender: String,
        type: WalletCore.CryptoType,
        amount: BigUInt,
        block: String, soraAsset: PolkaswapAsset?
    ) async throws -> Quote {
        guard let prefix = chain.prefix, amount.bitWidth <= 128 else { throw WalletError.unsupportedAsset }
        let rt = try await runtime(chain.id, block: block)
        let context = try await signingContext(chain.id, sender: sender, prefix: prefix, block: block)
        let builder = try rt.builder(
            dest: SS58AddressFactory().accountId(fromAddress: req.recipient, type: prefix),
            asset: req.assetID, amount: amount, keepAlive: req.keepAlive, context: context, soraAsset: soraAsset
        )
        let fee = try await substrateFee(rt, builder: builder, type: type, id: chain.id, block: block)
        return .substrate(rt, builder, type, fee, MortalTransfer(nonce: context.nonce, birth: context.height))
    }

    func signingContext(_ id: ChainID, sender: String, prefix: UInt16, block: String) async throws -> SubstrateRuntime.SigningContext {
        guard let header = try await rpc(id, "chain_getHeader", [block]) as? [String: Any],
              let number = header["number"], let height = try UInt64(exactly: Self.quantity(number)) else {
            throw WalletError.network("Missing block height.")
        }
        let index = try await rpc(id, "system_accountNextIndex", [sender])
        let nonce: UInt32?
        if let text = index as? String, text.hasPrefix("0x") {
            nonce = UInt32(text.dropFirst(2), radix: 16)
        } else {
            nonce = index as? UInt32
        }
        guard let nonce else { throw WalletError.network("Invalid account nonce.") }
        return try .init(sender: SS58AddressFactory().accountId(fromAddress: sender, type: prefix),
                         nonce: nonce, height: height, block: block)
    }

    func substrateFee(_ rt: SubstrateRuntime, builder: ExtrinsicBuilder, type: WalletCore.CryptoType,
                      id: ChainID, block: String) async throws -> BigUInt {
        let tx = try rt.encode(builder, crypto: type, signature: Data(repeating: 0, count: type == .ecdsa ? 65 : 64))
        let hex = tx.toHex(includePrefix: true)
        let fee: BigUInt
        if let info = try? await rpc(id, "payment_queryInfo", [hex, block]) as? [String: Any],
           let str = info["partialFee"] as? String, let result = BigUInt(str) {
            fee = result
        } else {
            // Modern nodes expose TransactionPaymentApi through state_call. SCALE query_info returns
            // WeightV2, DispatchClass, then the native u128 Balance.
            var length = UInt32(tx.count).littleEndian
            let input = tx + withUnsafeBytes(of: &length) { Data($0) }
            guard let raw = try await rpc(
                id,
                "state_call",
                ["TransactionPaymentApi_query_info", input.toHex(includePrefix: true), block]
            ) as? String else {
                throw WalletError.network("No transaction payment API.")
            }
            let data = try Data(hexStringSSF: raw)
            let decoder = try ScaleDecoder(data: data)
            _ = try BigUInt(scaleDecoder: decoder)
            _ = try BigUInt(scaleDecoder: decoder)
            let dispatch = try UInt8(scaleDecoder: decoder)
            guard dispatch <= 2, decoder.remained == 16 else { throw WalletError.network("Unexpected fee format.") }
            fee = BigUInt(Data(data.suffix(16).reversed()))
        }
        return fee
    }

    private func evaluateXor(_ request: TransferRequest, network: IrohaConnectNetwork,
                             review: FeeReview?) async throws -> (TransferPreparation, Result<Quote, WalletError>) {
        guard network.walletSendEnabled, request.assetID == .native(network.chainID), request.amount.decimals == 9,
              let units = BigUInt(request.amount.units) else { throw WalletError.unsupportedAsset }
        let wallet = try await store.wallet(request.walletID)
        let sender = try await store.address(of: request.walletID, on: network.chainID)
        guard NexusKeyAlgorithm.forAddress(sender) == .ed25519 else {
            throw WalletError.transferRejected("Sending on this Mac requires an Ed25519 SORA Nexus key.")
        }
        let ledger = IrohaLedger(deployment: network, session: session)
        let balance = try await ledger.funds(address: sender).transferable
        try await ledger.verifyTerms()
        let cost = BigUInt(NativeXorTransfer.feeUnits)
        let fee = try Self.amount(cost, decimals: 9)
        let available = try Self.amount(balance > cost ? balance - cost : 0, decimals: 9)
        var result = TransferPreparation(request: request, fee: .init(assetID: request.assetID, amount: fee),
                                         issues: [], maxSendable: available)
        if wallet.isWatchOnly || !wallet.hasRecoveryPhrase { result.issues.append(.watchOnlyWallet) }
        if request.amount.isZero { result.issues.append(.amountIsZero) }
        if units > balance { result.issues.append(.insufficientBalance(available: available)) }
        else if units + cost > balance { result.issues.append(.insufficientBalanceForFee(fee: fee)) }
        if !network.accepts(address: request.recipient) || NexusKeyAlgorithm.forAddress(request.recipient) != .ed25519 {
            result.issues.append(.invalidRecipient("Use an Ed25519 address for " + network.displayName + "."))
        } else if request.recipient == sender { result.issues.append(.recipientIsSender) }
        guard result.canSubmit else {
            return (result, .failure(.transferRejected("Review the transfer issues before submitting.")))
        }
        let draft = try ReviewedXorPayment(network: network, from: sender, recipient: request.recipient,
                                           amount: request.amount.plainString, fee: NativeXorTransfer.feeLimit, now: Date())
        if let review {
            guard case let .iroha(previous) = review.quote, previous.payment.ledger == draft.payment.ledger,
                  previous.payment.sender == draft.payment.sender, previous.payment.recipient == draft.payment.recipient,
                  previous.payment.amount == draft.payment.amount, previous.payment.fee == draft.payment.fee else {
                throw WalletError.transferRejected("Review the updated payment before signing.")
            }
        }
        return (result, .success(.iroha(draft)))
    }

    private func evaluate(_ req: TransferRequest, review: FeeReview? = nil) async -> (TransferPreparation, Result<Quote, WalletError>) {
        if req.assetID.chainID == Catalog.bitcoinID {
            return await evaluateBitcoin(req, review: review)
        }
        var result = TransferPreparation(request: req, fee: nil, issues: [], maxSendable: nil)
        do {
            guard !req.assetID.isPortfolioOnly else { throw WalletError.unsupportedAsset }
            let chain = try Catalog.chain(req.assetID.chainID)
            if let network = chain.ton {
                return try await evaluateTon(req, network: network, review: review)
            }
            if let network = chain.iroha {
                return try await evaluateXor(req, network: network, review: review)
            }
            let soraAsset = chain.id == .soraMainnet ? await catalogRegistry().byWalletID[req.assetID] : nil
            guard let decimals = chain.id == .soraMainnet ? soraAsset?.decimals : chain.assets.first(where: { $0.key == req.assetID.key })?.decimals,
                  let native = chain.assets.first, req.amount.decimals == decimals,
                  let amount = BigUInt(req.amount.units) else { throw WalletError.unsupportedAsset }
            let wallet = try await store.wallet(req.walletID)
            if wallet.isWatchOnly {
                result.issues.append(.watchOnlyWallet)
            }
            let sender = try await store.address(of: req.walletID, on: chain.id)
            if amount.isZero {
                result.issues.append(.amountIsZero)
            }
            // An incomplete draft still gets a fee and a maximum (quoted as a
            // transfer to the sender's own address); the issue names what is missing.
            let dest: String
            let recipientIsValid: Bool
            switch validateRecipient(req.recipient, on: chain.id) {
            case let .valid(normalized):
                dest = normalized
                recipientIsValid = true
            case .empty:
                result.issues.append(.invalidRecipient("Enter a recipient address."))
                dest = sender
                recipientIsValid = false
            case let .invalid(reason), let .wrongNetwork(reason):
                result.issues.append(.invalidRecipient(reason))
                dest = sender
                recipientIsValid = false
            }
            if recipientIsValid, sender == dest {
                result.issues.append(.recipientIsSender)
            }
            var normalized = req
            normalized.recipient = dest
            let block = chain.prefix != nil ? try await blockHash(chain.id) : nil
            if let soraAsset, !req.assetID.isNative, let block { try await verifyAsset(soraAsset, at: block) }
            // A token transfer also reads the native fee balance: both at one EVM head.
            var balanceBlock = block
            if chain.evmID != nil, !req.assetID.isNative {
                balanceBlock = try await evmHead(chain.id)
            }
            let balance = try await funds(req.assetID, address: sender, at: balanceBlock)
            result.maxSendable = try Self.amount(balance.transferable, decimals: decimals)
            if amount > balance.transferable, let available = result.maxSendable {
                result.issues.append(.insufficientBalance(available: available))
            }
            // Quote with an amount the account holds, so gas estimation does not revert.
            let quotedAmount = min(amount, balance.transferable)
            let quote: Quote
            if let block, recipientIsValid, amount < balance.minimum {
                let recipient = try await funds(req.assetID, address: dest, at: block)
                if !amount.isZero,
                   req.assetID.isNative ? recipient.free + amount < balance.minimum : !recipient.exists {
                    try result.issues.append(.belowExistentialDeposit(minimum: Self.amount(
                        balance.minimum,
                        decimals: decimals
                    )))
                }
            }

            func freshQuote(_ quantity: BigUInt) async throws -> Quote {
                if let block, let account = wallet.account(for: .substrate) {
                    return try await substrateQuote(
                        normalized,
                        chain: chain,
                        sender: sender,
                        type: account.cryptoType,
                        amount: quantity,
                        block: block, soraAsset: soraAsset
                    )
                }
                if chain.ecosystem == .solana {
                    guard let lamports = UInt64(exactly: quantity) else { throw WalletError.unsupportedAsset }
                    if !req.assetID.isNative, recipientIsValid, sender != dest {
                        return try await solanaTokenQuote(req.assetID, sender: sender, recipient: dest, amount: lamports)
                    }
                    return try await solanaQuote(chain.id, sender: sender, recipient: dest, lamports: lamports)
                }
                return try await .evm(evmQuote(normalized, chain: chain, sender: sender, amount: quantity))
            }

            if let review, case let .evm(tx) = review.quote {
                quote = try await .evm(refresh(tx, chain: chain.id, sender: sender))
            } else {
                quote = try await freshQuote(quotedAmount)
                if let review, case let .solana(current, _, _) = quote, !req.assetID.isNative {
                    guard case let .solana(previous, _, _) = review.quote,
                          SolanaWire.samePayment(previous, current),
                          quote.accountDeposit == review.quote.accountDeposit, quote.cost == review.quote.cost else {
                        throw WalletError.transferRejected(
                            "Solana token accounts or costs changed. Review the payment again."
                        )
                    }
                }
                if let review, quote.cost > review.quote.cost {
                    throw WalletError.transferRejected("The current fee exceeds the reviewed fee. Review again.")
                }
            }
            let fee = try Self.amount(quote.cost, decimals: native.decimals)
            result.fee = FeeEstimate(assetID: .native(chain.id), amount: fee)
            if case let .solana(_, _, validity) = quote, let rent = validity.accountDeposit {
                guard review == nil || review?.quote.accountDeposit == rent else {
                    throw WalletError.transferRejected("The recipient account deposit changed. Review the transfer again.")
                }
                result.fee?.accountDeposit = try Self.amount(BigUInt(rent), decimals: native.decimals)
            }
            let feeBalance = req.assetID.isNative ? balance : try await funds(
                .native(chain.id),
                address: sender,
                at: balanceBlock
            )
            let keep = chain.prefix != nil && (req.keepAlive || !req.assetID.isNative)
            let capacity = TransferCapacity(
                balance: balance,
                native: feeBalance,
                fee: quote.cost,
                request: req,
                preserveAsset: keep
            )
            if capacity.insufficientFee {
                result.issues.append(.insufficientBalanceForFee(fee: fee))
            }
            let cost = req.assetID.isNative ? quote.cost : 0
            if chain.ecosystem == .solana, !req.assetID.isNative, feeBalance.transferable > quote.cost {
                let minimum = try await BigUInt(Self.solanaInteger(rpc(chain.id, "getMinimumBalanceForRentExemption", [0])))
                if feeBalance.transferable - quote.cost < minimum {
                    result.issues.append(.wouldReapSender(minimumRemaining: try Self.amount(minimum, decimals: native.decimals)))
                }
            }
            if chain.ecosystem == .solana, req.assetID.isNative, recipientIsValid, !amount.isZero, amount <= capacity.maximum {
                // A system account may close at zero, but a transfer must not
                // leave either account with a new rent-paying balance.
                let minimum = try await BigUInt(Self.solanaInteger(rpc(chain.id, "getMinimumBalanceForRentExemption", [0])))
                let remainder = capacity.maximum - amount
                if remainder > 0, remainder < minimum {
                    result.issues.append(.wouldReapSender(minimumRemaining: try Self.amount(minimum, decimals: decimals)))
                }
                let recipientBalance = try await solanaRecipientBalance(dest, on: chain.id)
                if recipientBalance + amount < minimum {
                    result.issues.append(.belowExistentialDeposit(minimum: try Self.amount(minimum, decimals: decimals)))
                }
            }
            if review == nil, capacity.maximum > 0, chain.ecosystem != .solana {
                let candidateFee = capacity.maximum == quotedAmount ? quote.cost : try? await freshQuote(capacity.maximum).cost
                if let candidateFee {
                    let bufferedFee = candidateFee + (candidateFee + 19) / 20
                    let conservative = TransferCapacity(
                        balance: balance,
                        native: feeBalance,
                        fee: bufferedFee,
                        request: req,
                        preserveAsset: keep
                    )
                    result.maxSendable = try Self.amount(min(capacity.maximum, conservative.maximum), decimals: decimals)
                } else {
                    result.maxSendable = nil
                }
            } else {
                result.maxSendable = try Self.amount(capacity.maximum, decimals: decimals)
            }
            if keep, amount + cost > balance.preserved, amount + cost <= balance.transferable {
                try result.issues.append(.wouldReapSender(minimumRemaining: Self.amount(
                    balance.minimum,
                    decimals: decimals
                )))
            }
            return (result, .success(quote))
        } catch {
            let failure = error as? WalletError ?? .network("Could not prepare transfer.")
            switch failure {
            case let .invalidAddress(reason): result.issues.append(.invalidRecipient(reason))
            case .unsupportedAsset: result.issues.append(.unsupportedAsset)
            default: result.issues.append(.network(failure.localizedDescription))
            }
            result.maxSendable = nil
            return (result, .failure(failure))
        }
    }

    func prepare(_ request: TransferRequest) async -> TransferPreparation {
        let (result, quote) = await evaluate(request)
        reviewedFees = reviewedFees.filter { $0.value.expires > .now }
        if result.canSubmit, case let .success(quote) = quote {
            reviewedFees[request] = FeeReview(quote: quote, expires: .now.advanced(by: .seconds(180)))
        } else {
            reviewedFees[request] = nil
        }
        return result
    }

    /// What a submission holds from before it reads the nonce until the node
    /// accepts it: the sender account on the network, since the node counts
    /// nonces per account and several wallets can hold one account (the
    /// Substrate paths and password rules of one phrase share its EVM account).
    func transferSlot(_ request: TransferRequest) async throws -> String {
        let id = request.assetID.chainID
        if let network = try Catalog.chain(id).ton {
            let sender = try await store.tonAccount(for: request.walletID)
            return TonTransferTransactionRequest.submissionKey(network: network == .testnet ? .testnet : .mainnet,
                                                                sender: sender.rawAddress)
        }
        return try await id.rawValue + "/" + store.address(of: request.walletID, on: id)
    }

    func submit(
        _ request: TransferRequest,
        approval: UserApproval
    ) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        guard !request.assetID.isPortfolioOnly else { throw WalletError.unsupportedAsset }
        let id = request.assetID.chainID
        let slot = try await transferSlot(request)
        let owner = try await store.beginTransfer(slot)
        do {
            guard let reviewed = reviewedFees[request], reviewed.expires > .now else {
                throw WalletError.transferRejected("Review this transfer for a current fee quote.")
            }
            if id == Catalog.bitcoinID,
               case let .bitcoin(reviewedBitcoin) = reviewed.quote {
                let previous = try await store.localTransfers(shownIn: request.walletID)
                guard !previous.contains(where: { record in
                    record.item.assetID == request.assetID && record.item.status == .pending &&
                        record.item.amount == request.amount && record.item.counterparty == reviewedBitcoin.recipient
                }) else {
                    throw WalletError.transferRejected("This Bitcoin payment is already pending. Check Activity before sending again.")
                }
            }
            let (prepared, result) = await evaluate(request, review: reviewed)
            let quote = try result.get()
            guard prepared.canSubmit else {
                throw WalletError.transferRejected("Review the transfer issues before submitting.")
            }
            if case .substrate = quote, let selected = await selectedNode(for: id), selected.url.scheme != "wss" {
                throw WalletError.network("Select a secure WebSocket node to submit on this network.")
            }
            var solanaValidity: SolanaBlockhashValidity?
            let mortality: MortalTransfer?
            var bitcoinQuote: BitcoinQuote?
            let bytes: Data
            let hash: String
            switch quote {
            case let .substrate(rt, builder, type, _, mortal):
                mortality = mortal
                let sig = try await store.sign(
                    rt.payload(builder),
                    walletID: request.walletID,
                    ecosystem: .substrate,
                    approval: approval
                )
                bytes = try rt.encode(builder, crypto: type, signature: sig)
                hash = try bytes.blake2b32().toHex(includePrefix: true)
            case let .ton(payment):
                guard payment.request.submissionKey == slot else { throw WalletError.invalidSeed }
                mortality = nil
                let signed = try await store.signTonSubmission(payment.request,
                    walletID: request.walletID, approval: approval, epoch: store.generation)
                bytes = signed.boc
                hash = signed.messageHashHex
            case let .iroha(draft):
                let previous = try await store.localTransfers(shownIn: request.walletID)
                guard !previous.contains(where: {
                    $0.item.assetID == request.assetID && $0.item.status == .pending &&
                        $0.item.amount == request.amount && $0.item.counterparty == request.recipient
                }) else {
                    throw WalletError.transferRejected("This payment is pending. Check Activity before sending again.")
                }
                mortality = nil
                bytes = try await draft.authorize(wallet: request.walletID, signer: store, approval: approval)
                hash = draft.payment.transactionHash
            case let .solana(message, _, validity):
                let recipient = request.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
                let pending = try await store.localTransfers(shownIn: request.walletID).filter {
                    $0.item.status == .pending && $0.item.assetID == request.assetID &&
                        $0.item.counterparty?.trimmingCharacters(in: .whitespacesAndNewlines) == recipient && $0.item.amount == request.amount
                }
                if !pending.isEmpty {
                    await reconcile(pending)
                    let pendingIDs = Set(pending.map { $0.item.id })
                    if try await store.localTransfers(shownIn: request.walletID).contains(where: {
                        pendingIDs.contains($0.item.id) && $0.item.status != .failed
                    }) {
                        throw WalletError.transferRejected("A matching Solana payment is in Activity. Check its status before sending again.")
                    }
                }
                solanaValidity = validity
                mortality = nil
                let signature = try await store.sign(message, walletID: request.walletID, ecosystem: .solana, approval: approval)
                bytes = try SolanaWire.transaction(message: message, signature: signature)
                hash = SolanaWire.base58(signature)
            case let .evm(tx):
                mortality = nil
                let sig = try await store.sign(
                    tx.encode(),
                    walletID: request.walletID,
                    ecosystem: .evm,
                    approval: approval
                )
                bytes = try tx.encode(signature: sig)
                hash = try bytes.keccak256().toHex(includePrefix: true)
            case let .bitcoin(transaction):
                mortality = nil
                bitcoinQuote = transaction
                let signed = try await store.signBitcoin(transaction, walletID: request.walletID, approval: approval)
                bytes = try Data(hexStringSSF: signed.txHex)
                hash = signed.txid
            }
            let chain = try Catalog.chain(id)
            let item = ActivityItem(
                id: id.rawValue + "/" + hash,
                walletID: request.walletID,
                assetID: request.assetID,
                direction: .outgoing,
                counterparty: bitcoinQuote?.recipient ?? request.recipient,
                amount: request.amount,
                fee: chain.iroha != nil ? nil : try quote.accountDeposit.map { try Self.amount(quote.cost - BigUInt($0), decimals: 9) } ?? prepared.fee?.amount,
                timestamp: Date(),
                status: .pending,
                hash: hash,
                explorerURL: chain.explorer?.transactionURL(hash: hash),
                assetSymbol: id == .soraMainnet ? await catalogRegistry().byWalletID[request.assetID]?.symbol : nil
            )
            guard reviewed.expires > .now, reviewedFees[request]?.id == reviewed.id else {
                throw WalletError.transferRejected("The fee review expired or changed. Review the transfer again.")
            }
            reviewedFees[request] = nil
            return try await trackSubmission(bytes, item: item, chain: chain, slot: slot, owner: owner,
                                             mortality: mortality, solanaValidity: solanaValidity, bitcoinQuote: bitcoinQuote)
        } catch { await store.endTransfer(slot, owner: owner); throw error }
    }

    func trackSubmission(_ bytes: Data, item: ActivityItem, chain: Catalog.Network, slot: String, owner: UUID,
                         mortality: MortalTransfer?, solanaValidity: SolanaBlockhashValidity? = nil,
                         bitcoinQuote: BitcoinQuote? = nil, approvedGeneration: UInt64? = nil,
                         beforeWrite: (@Sendable () async throws -> Void)? = nil) async throws
        -> AsyncThrowingStream<TransferProgress, Error> {
        try await store.record(item, mortality: mortality, solanaValidity: solanaValidity,
                               bitcoinInputs: bitcoinQuote?.inputs, bitcoinBytes: bitcoinQuote == nil ? nil : bytes,
                               approvedGeneration: approvedGeneration)
        let pair = AsyncThrowingStream<TransferProgress, Error>.makeStream()
        pair.continuation.yield(.signed)
        // Finish tracking even if the view that requested the send is dismissed.
        Task {
            do {
                let fee: TokenAmount?
                if let descriptor = bitcoinQuote?.descriptor {
                    fee = try await broadcastBitcoin(bytes.toHex(includePrefix: false), item: item, updates: pair.continuation) {
                        await self.bitcoin.invalidate(descriptor)
                        await self.store.endTransfer(slot, owner: owner)
                    }
                } else {
                    fee = try await broadcast(bytes, item: item, chain: chain, updates: pair.continuation, solanaValidity: solanaValidity, beforeWrite: beforeWrite) {
                        await self.store.endTransfer(slot, owner: owner)
                    }
                }
                _ = try? await store.update(item, status: .success, actualFee: fee)
                pair.continuation.yield(.finalized)
            } catch let unsent as SubmissionNotSent {
                try? await store.discardUnsent(item)
                await store.endTransfer(slot, owner: owner)
                pair.continuation.finish(throwing: unsent.reason)
                return
            } catch {
                if case WalletError.transferRejected = error {
                    _ = try? await store.update(item, status: .failed)
                    pair.continuation.yield(.failed(reason: error.localizedDescription))
                } else {
                    pair.continuation.yield(.outcomeUnknown(reason: error.localizedDescription))
                }
            }
            await store.endTransfer(slot, owner: owner)
            pair.continuation.finish()
        }
        return pair.stream
    }
}
