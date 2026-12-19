import Foundation
import SSFUtils
import WalletCore

struct BitcoinQuote {
    let selection: BitcoinUtxoSelectionResult
    let recipient: String
    let amount: Int64
    let descriptor: BitcoinDiscovery

    var inputs: [BitcoinOutpoint] { selection.selectedUtxos.map(\.outpoint) }
}

extension NetworkServices {
    nonisolated static func validateBitcoinRecipient(_ address: String) -> RecipientValidation {
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        switch BitcoinAddressSupport.classify(address, network: .mainnet) {
        case let .supported(recipient): return .valid(normalized: recipient.address)
        case .wrongNetwork: return .wrongNetwork(reason: "Enter a Bitcoin mainnet address.")
        case .unsupported: return .invalid(reason: "This Bitcoin address type is unsupported.")
        case .invalid: return .invalid(reason: "Enter a valid Bitcoin address.")
        }
    }

    func evaluateBitcoin(
        _ request: TransferRequest,
        review: FeeReview?
    ) async -> (TransferPreparation, Result<Quote, WalletError>) {
        var result = TransferPreparation(request: request, fee: nil, issues: [], maxSendable: nil)
        do {
            guard request.assetID == BitcoinNetworkService.assetID,
                  request.amount.decimals == BitcoinNetworkService.decimals,
                  let amount = Int64(request.amount.units), amount >= 0, amount <= BitcoinUtxoSelector.maxSatoshi else {
                throw WalletError.unsupportedAsset
            }
            let descriptor = try await store.bitcoinDiscovery(of: request.walletID)
            let scan = try await bitcoin.scan(descriptor)
            guard try await store.bitcoinDiscovery(of: request.walletID) == descriptor else { throw WalletError.walletNotFound }
            if let review, case let .bitcoin(previous) = review.quote, previous.descriptor != descriptor {
                throw WalletError.transferRejected("Bitcoin recovery settings changed. Review the payment again.")
            }
            let own = scan.all
            let recipient: BitcoinAddressSupport.Recipient
            if let valid = BitcoinAddressSupport.recipient(request.recipient, network: .mainnet) {
                recipient = valid
                if own.contains(where: { $0.address == valid.address }) {
                    result.issues.append(.recipientIsSender)
                }
            } else {
                let validation = Self.validateBitcoinRecipient(request.recipient)
                switch validation {
                case let .invalid(reason), let .wrongNetwork(reason): result.issues.append(.invalidRecipient(reason))
                default: result.issues.append(.invalidRecipient("Enter a recipient address."))
                }
                guard let fallback = BitcoinAddressSupport.recipient(scan.nextReceive.address, network: .mainnet) else {
                    throw WalletError.storage("The wallet's Bitcoin address is invalid.")
                }
                recipient = fallback
            }
            if amount == 0 {
                result.issues.append(.amountIsZero)
            } else if amount < recipient.kind.dustSats {
                result.issues.append(.belowMinimumAmount(minimum: try BitcoinNetworkService.amount(recipient.kind.dustSats)))
            }

            let reserved = try await store.reservedBitcoinInputs()
            let coins = try await bitcoin.unspent(in: scan, excluding: reserved)
            guard !coins.isEmpty else {
                let zero = try BitcoinNetworkService.amount(0)
                result.maxSendable = zero
                result.issues.append(.insufficientBalance(available: zero))
                return (result, .failure(.transferRejected("No confirmed Bitcoin is available to send.")))
            }

            let rate = try await bitcoin.indexer.feeRate()
            let selector = BitcoinUtxoSelector()
            let sweep = try selector.sweep(feeRateSatPerVbyte: rate, utxos: coins, recipientOutputVbytes: recipient.kind.outputVbytes)
            let maxAmount = sweep.maxSendableSats < recipient.kind.dustSats ? 0 : sweep.maxSendableSats
            result.maxSendable = try BitcoinNetworkService.amount(maxAmount)
            if amount > maxAmount {
                if amount > sweep.inputTotalSats {
                    result.issues.append(.insufficientBalance(available: try BitcoinNetworkService.amount(sweep.inputTotalSats)))
                } else if amount >= recipient.kind.dustSats {
                    result.issues.append(.insufficientBalanceForFee(fee: try BitcoinNetworkService.amount(sweep.feeSats)))
                }
            }

            guard maxAmount > 0 else {
                let fee = try BitcoinNetworkService.amount(sweep.feeSats)
                result.fee = FeeEstimate(assetID: request.assetID, amount: fee)
                return (result, .failure(.transferRejected("Available Bitcoin does not cover the minimum payment and fee.")))
            }
            let quotedAmount = min(max(amount, recipient.kind.dustSats), maxAmount)
            let selection = try selector.select(
                amountSats: quotedAmount,
                changeAddress: scan.nextChange.address,
                feeRateSatPerVbyte: rate,
                utxos: coins,
                recipientOutputVbytes: recipient.kind.outputVbytes
            )
            let quote = Quote.bitcoin(.init(selection: selection, recipient: recipient.address, amount: quotedAmount, descriptor: descriptor))
            if let review, quote.cost > review.quote.cost {
                throw WalletError.transferRejected("The current Bitcoin fee exceeds the reviewed fee. Review again.")
            }
            result.fee = FeeEstimate(assetID: request.assetID, amount: try BitcoinNetworkService.amount(selection.feeSats))
            return (result, .success(quote))
        } catch {
            let failure = error as? WalletError ?? .network("Could not prepare the Bitcoin transfer.")
            result.issues.append(failure == .unsupportedAsset ? .unsupportedAsset : .network(failure.localizedDescription))
            result.maxSendable = nil
            return (result, .failure(failure))
        }
    }

    func broadcastBitcoin(
        _ hex: String,
        item: ActivityItem,
        updates: AsyncThrowingStream<TransferProgress, Error>.Continuation,
        accepted: () async -> Void
    ) async throws -> TokenAmount? {
        guard let hash = item.hash else { throw WalletError.storage("Missing Bitcoin transaction hash.") }
        guard await bitcoin.beginBroadcast(hash) else {
            throw WalletError.network("Bitcoin submission is already being checked. See Activity.")
        }
        try await bitcoin.indexer.broadcast(hex, txid: hash)
        await accepted()
        updates.yield(.broadcast(hash: hash, explorerURL: item.explorerURL))
        return try await pollFinality(until: Date().addingTimeInterval(tracking.bitcoinDeadline)) {
            guard let transaction = try await self.bitcoin.indexer.transaction(hash), transaction.status.confirmed,
                  let block = transaction.status.blockHash else { return .waiting }
            updates.yield(.included(blockHash: block))
            return .confirmed(try transaction.fee.map(BitcoinNetworkService.amount))
        }
    }

    func reconcileBitcoin(_ record: LocalTransfer) async throws {
        guard let hash = record.item.hash else { return }
        if let transaction = try await bitcoin.indexer.transaction(hash) {
            if transaction.status.confirmed {
                let fee = try transaction.fee.map(BitcoinNetworkService.amount)
                try await store.update(record.item, status: .success, actualFee: fee)
            }
            return
        }
        // A confirmed conflicting spend proves the original signed transaction cannot confirm.
        for input in record.bitcoinInputs ?? [] {
            let spend = try await bitcoin.indexer.outspend(input)
            if spend.spent, spend.status?.confirmed == true, let txid = spend.txid,
               try BitcoinIndexerRoutes.normalizeTxid(txid) != hash {
                try await store.update(record.item, status: .failed)
                return
            }
        }

        guard let bytes = try await store.bitcoinBroadcastBytes(record.item),
              await bitcoin.beginBroadcast(hash) else { return }
        try await bitcoin.indexer.broadcast(bytes.toHex(includePrefix: false), txid: hash)
        if let descriptor = try? await store.bitcoinDiscovery(of: record.item.walletID) {
            await bitcoin.invalidate(descriptor)
        }
        if let transaction = try await bitcoin.indexer.transaction(hash), transaction.status.confirmed {
            let fee = try transaction.fee.map(BitcoinNetworkService.amount)
            try await store.update(record.item, status: .success, actualFee: fee)
        }
    }
}

extension EngineStore {
    func signBitcoin(_ quote: BitcoinQuote, walletID: WalletID, approval: UserApproval) async throws -> BitcoinBuiltTransaction {
        let paths = Set(quote.selection.selectedUtxos.compactMap(\.derivationPath)).sorted()
        let keys = try await bitcoinSigningKeys(of: walletID, paths: paths, approval: approval)
        guard try bitcoinDiscovery(of: walletID) == quote.descriptor else { throw WalletError.walletNotFound }
        do {
            return try BitcoinTransactionBuilder.buildP2wpkhTransaction(
                privateKeys: keys,
                inputs: quote.selection.selectedUtxos,
                outputs: [.init(address: quote.recipient, valueSats: quote.amount)],
                changeAddress: quote.selection.changeAddress,
                feeSats: quote.selection.feeSats
            )
        } catch {
            throw WalletError.transferRejected("Could not sign the reviewed Bitcoin transaction.")
        }
    }
}
