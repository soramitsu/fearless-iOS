import Foundation

final class BitcoinSendService {
    /// How often a transaction that may have been accepted is looked up before the wallet
    /// reports that it does not know what happened. Indexers list a mempool transaction a
    /// moment after their node accepts it.
    struct StatusPolling: Equatable {
        let attempts: Int
        let interval: TimeInterval

        static let standard = StatusPolling(attempts: 3, interval: 2)
        static let once = StatusPolling(attempts: 1, interval: 0)
    }

    private let planner: BitcoinSendPlanner
    private let broadcaster: BitcoinTransactionBroadcaster
    private let client: BitcoinIndexerClientProtocol
    private let resolver: BitcoinPendingBroadcastResolver
    private let pendingStore: BitcoinPendingBroadcastStoring
    private let statusPolling: StatusPolling
    private let now: () -> Date

    init(
        planner: BitcoinSendPlanner,
        broadcaster: BitcoinTransactionBroadcaster,
        client: BitcoinIndexerClientProtocol,
        pendingStore: BitcoinPendingBroadcastStoring = BitcoinPendingBroadcastStore.shared,
        statusPolling: StatusPolling = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.planner = planner
        self.broadcaster = broadcaster
        self.client = client
        resolver = BitcoinPendingBroadcastResolver(client: client)
        self.pendingStore = pendingStore
        self.statusPolling = statusPolling
        self.now = now
    }

    convenience init(
        client: BitcoinIndexerClientProtocol,
        pendingStore: BitcoinPendingBroadcastStoring = BitcoinPendingBroadcastStore.shared,
        statusPolling: StatusPolling = .standard
    ) {
        self.init(
            planner: BitcoinSendPlanner(client: client),
            broadcaster: BitcoinTransactionBroadcaster(client: client),
            client: client,
            pendingStore: pendingStore,
            statusPolling: statusPolling
        )
    }

    func prepare(
        _ request: BitcoinSendRequest,
        validateAccount: () throws -> Void = {}
    ) async throws -> BitcoinPreparedSendTransaction {
        let plan = try await planner.plan(
            amountSats: request.amountSats,
            sources: request.sources,
            recipientAddress: request.recipientAddress,
            changeAddress: request.changeAddress,
            feeRateSatPerVbyte: request.feeRateSatPerVbyte,
            feeTargetBlocks: request.feeTargetBlocks,
            includeUnconfirmed: request.includeUnconfirmed,
            maxInputs: request.maxInputs,
            requiredOutpoints: request.requiredOutpoints,
            network: request.network,
            baseURL: request.baseURL,
            validateAccount: validateAccount
        )
        if let expectedFeeSats = request.expectedFeeSats,
           plan.feeSats != expectedFeeSats {
            throw BitcoinSendServiceError.feeQuoteMismatch
        }
        try Task.checkCancellation()
        try validateAccount()
        let transaction = try BitcoinTransactionBuilder.buildP2wpkhTransaction(
            mnemonic: request.mnemonic,
            passphrase: request.passphrase,
            inputs: plan.selectedUtxos,
            outputs: [BitcoinPaymentOutput(address: plan.recipientAddress, valueSats: plan.amountSats)],
            changeAddress: plan.changeAddress,
            feeSats: plan.feeSats,
            network: request.network.keyDerivationNetwork
        )

        guard transaction.feeSats == plan.feeSats, transaction.changeSats == plan.changeSats else {
            throw BitcoinSendServiceError.plannedTransactionMismatch
        }

        return BitcoinPreparedSendTransaction(
            plan: plan,
            transaction: transaction
        )
    }

    /// Signs and broadcasts one payment. With a `scope` the signed transaction is recorded
    /// before it leaves the device, so that whatever happens next (a timeout, a crash, a lost
    /// reply) the wallet still knows a payment may be in flight and never builds a second one
    /// from other coins. The record stays after a success too, until `acknowledge` says that the user
    /// has seen it. `sourceAddress` names the account in the record. `replacing` are the
    /// unresolved transfers this payment supersedes, whichever wallet filed them; the request must
    /// then require their inputs.
    func send(
        _ request: BitcoinSendRequest,
        scope: BitcoinPendingBroadcastScope? = nil,
        sourceAddress: String? = nil,
        replacing: [BitcoinPendingBroadcast] = [],
        validateAccount: () throws -> Void = {}
    ) async throws -> BitcoinSentTransaction {
        let prepared = try await prepare(request, validateAccount: validateAccount)
        try validateAccount()
        let spent = Set(prepared.plan.selectedUtxos.map(\.outpoint))
        guard replacing.allSatisfy({ $0.inputs.allSatisfy { spent.contains($0.outpoint.normalized) } }) else {
            throw BitcoinSendServiceError.replacementDoesNotConflict
        }

        let record = scope.map { scope in
            BitcoinPendingBroadcast(
                walletId: scope.walletId,
                chainId: scope.chainId,
                txid: prepared.transaction.txid,
                txHex: prepared.transaction.txHex,
                amountSats: prepared.plan.amountSats,
                feeSats: prepared.plan.feeSats,
                recipientAddress: prepared.plan.recipientAddress,
                inputs: prepared.plan.selectedUtxos.map {
                    BitcoinPendingBroadcast.Input(txid: $0.txid, vout: $0.vout, valueSats: $0.valueSats)
                },
                createdAt: now(),
                sourceAddress: sourceAddress,
                replaced: replacing.flatMap(\.replacementLineage),
                superseded: replacing
            )
        }
        if let scope, let record {
            do {
                try pendingStore.save(record, for: scope)
            } catch {
                throw BitcoinSendServiceError.pendingBroadcastNotRecorded
            }
            // The new record carries them; one filed under this wallet is already overwritten.
            for replaced in replacing where replaced.scope != scope {
                pendingStore.clear(txid: replaced.txid, for: replaced.scope)
            }
        }

        do {
            try await deliver(
                txHex: prepared.transaction.txHex,
                txid: prepared.transaction.txid,
                network: request.network,
                baseURL: request.baseURL
            )
        } catch let error as BitcoinSendServiceError {
            switch error {
            case .broadcastNotSent, .broadcastRejected:
                // No node has this transaction and nobody else holds it: it cannot land. The
                // transfers it was meant to replace are exactly as unresolved as before.
                if let record {
                    settle(record, leaving: replacing)
                }
            default:
                break
            }
            throw error
        }

        return BitcoinSentTransaction(
            broadcastTxid: prepared.transaction.txid,
            prepared: prepared
        )
    }

    /// Looks up a recorded transfer. One that can never confirm is forgotten; what it replaced and may
    /// still confirm is then recorded again on its own, for the caller to look up in turn. One that
    /// reached the network stays recorded until the user has seen that (`acknowledge`). Builds and
    /// signs nothing.
    func checkPending(
        _ record: BitcoinPendingBroadcast,
        network: BitcoinIndexerNetwork,
        baseURL: String?
    ) async -> BitcoinPendingBroadcastCheck {
        switch await resolver.status(of: record, network: network, baseURL: baseURL) {
        case .seen:
            return .sent(txid: record.txid)
        case let .replacedTransferSeen(txid):
            return .sent(txid: txid)
        case let .dead(lost):
            return settle(record, leaving: record.mayStillConfirm(without: lost)) ? .none : .unresolved(record)
        case .unknown:
            return .unresolved(record)
        }
    }

    /// Offers the recorded transaction to the network again. The bytes are the ones signed the
    /// first time, so however often this runs it is the same payment and can be confirmed once.
    func rebroadcast(
        _ record: BitcoinPendingBroadcast,
        network: BitcoinIndexerNetwork,
        baseURL: String?
    ) async throws -> String {
        do {
            try await deliver(txHex: record.txHex, txid: record.txid, network: network, baseURL: baseURL)
            return record.txid
        } catch is BitcoinSendServiceError {
            // A refusal now says nothing about the earlier attempt; only the chain does.
            switch await resolver.status(of: record, network: network, baseURL: baseURL) {
            case .seen:
                return record.txid
            case let .replacedTransferSeen(txid):
                throw BitcoinSendServiceError.replacedTransferSent(txid: txid)
            case let .dead(lost):
                settle(record, leaving: record.mayStillConfirm(without: lost))
                throw BitcoinSendServiceError.pendingTransferCannotConfirm(txid: record.txid)
            case .unknown:
                throw BitcoinSendServiceError.broadcastOutcomeUnknown(txid: record.txid)
            }
        }
    }

    /// The user has seen that `txid` reached the network. The record that held it goes; what else it
    /// replaced and may still confirm is recorded again on its own. Without this call the next payment
    /// finds the transfer sent, says so and stops once.
    @discardableResult
    func acknowledge(txid: String, among held: [BitcoinPendingBroadcast]) -> Bool {
        if let record = held.first(where: { $0.txid == txid }) {
            forget(record)
            return true
        }
        guard let record = held.first(where: { $0.replacementLineage.contains { $0.txid == txid } }) else {
            return false
        }
        return settle(record, leaving: record.mayStillConfirm(after: txid))
    }

    /// Where the record is filed, whichever wallet asks.
    private func forget(_ record: BitcoinPendingBroadcast) {
        pendingStore.clear(txid: record.txid, for: record.scope)
    }

    /// Records each of `transfers` where it was filed, and only then lets go of `record`: a crash in
    /// between leaves a transfer held twice, never one that nothing holds. Returns false, with
    /// `record` still in place, when one could not be written.
    @discardableResult
    private func settle(_ record: BitcoinPendingBroadcast, leaving transfers: [BitcoinPendingBroadcast]) -> Bool {
        let inPlace = transfers.firstIndex { $0.scope == record.scope }
        do {
            for (index, transfer) in transfers.enumerated() where index != inPlace {
                let filed = pendingStore.pending(for: transfer.scope)
                let isFree = filed.map { $0.txid == transfer.txid } ?? true
                let transfer = isFree ? transfer : transfer.filedAlone
                try pendingStore.save(transfer, for: transfer.scope)
            }
            if let inPlace {
                try pendingStore.save(transfers[inPlace], for: record.scope)
            } else {
                forget(record)
            }
            return true
        } catch {
            return false
        }
    }

    /// Returns once a node is known to hold the transaction. Throws `broadcastNotSent` or
    /// `broadcastRejected` only when no node can hold it, and `broadcastOutcomeUnknown` for
    /// everything in between.
    private func deliver(
        txHex: String,
        txid: String,
        network: BitcoinIndexerNetwork,
        baseURL: String?
    ) async throws {
        let failure: BitcoinBroadcastFailure
        do {
            let broadcast = try await broadcaster.broadcast(txHex: txHex, network: network, baseURL: baseURL)
            if broadcast.txid == txid {
                return
            }
            // A node took something but names it differently: treat it as possibly sent.
            failure = BitcoinBroadcastFailure(attempts: [.ambiguous])
        } catch {
            failure = BitcoinBroadcastFailure(error: error)
        }

        if failure.isDefinitelyNotSent {
            throw BitcoinSendServiceError.broadcastNotSent
        }

        // "Already in mempool", a timeout after the node accepted it, a gateway error on the
        // way back: all of these fail the request although the payment went out.
        let lookups = failure.mayHaveReachedNetwork ? max(1, statusPolling.attempts) : 1
        for attempt in 0 ..< lookups {
            if attempt > 0, statusPolling.interval > 0 {
                try? await Task.sleep(nanoseconds: UInt64(statusPolling.interval * 1_000_000_000))
            }
            if (try? await client.transactionStatus(txid: txid, network: network, baseURL: baseURL)) != nil {
                return
            }
        }

        if !failure.mayHaveReachedNetwork, let reason = failure.rejectionReason {
            throw BitcoinSendServiceError.broadcastRejected(reason: reason)
        }
        throw BitcoinSendServiceError.broadcastOutcomeUnknown(txid: txid)
    }
}

enum BitcoinPendingBroadcastCheck: Equatable {
    /// It can never confirm; it is no longer tracked. A transfer it replaced may be, again.
    case none
    /// An earlier transfer reached the network. It is tracked until the user has seen that.
    case sent(txid: String)
    /// An earlier transfer may still be in flight.
    case unresolved(BitcoinPendingBroadcast)
}

struct BitcoinSendRequest: Equatable {
    let mnemonic: String
    let amountSats: Int64
    let sources: [BitcoinUtxoSource]
    let recipientAddress: String
    let passphrase: String
    let changeAddress: String?
    let feeRateSatPerVbyte: Double?
    let expectedFeeSats: Int64?
    let feeTargetBlocks: Int
    let includeUnconfirmed: Bool
    let maxInputs: Int
    /// Coins the transaction must spend (the inputs of an unresolved transfer it replaces).
    let requiredOutpoints: [BitcoinOutpoint]
    let network: BitcoinIndexerNetwork
    let baseURL: String?

    init(
        mnemonic: String,
        amountSats: Int64,
        sources: [BitcoinUtxoSource],
        recipientAddress: String,
        passphrase: String = "",
        changeAddress: String? = nil,
        feeRateSatPerVbyte: Double? = nil,
        expectedFeeSats: Int64? = nil,
        feeTargetBlocks: Int = BitcoinFeeEstimator.defaultTargetBlocks,
        includeUnconfirmed: Bool = false,
        maxInputs: Int = BitcoinUtxoSelector.defaultMaxInputs,
        requiredOutpoints: [BitcoinOutpoint] = [],
        network: BitcoinIndexerNetwork = .mainnet,
        baseURL: String? = nil
    ) {
        self.mnemonic = mnemonic
        self.amountSats = amountSats
        self.sources = sources
        self.recipientAddress = recipientAddress
        self.passphrase = passphrase
        self.changeAddress = changeAddress
        self.feeRateSatPerVbyte = feeRateSatPerVbyte
        self.expectedFeeSats = expectedFeeSats
        self.feeTargetBlocks = feeTargetBlocks
        self.includeUnconfirmed = includeUnconfirmed
        self.maxInputs = maxInputs
        self.requiredOutpoints = requiredOutpoints
        self.network = network
        self.baseURL = baseURL
    }
}

struct BitcoinPreparedSendTransaction: Equatable {
    let plan: BitcoinSendPlan
    let transaction: BitcoinBuiltTransaction
}

struct BitcoinSentTransaction: Equatable {
    let broadcastTxid: String
    let prepared: BitcoinPreparedSendTransaction
}

enum BitcoinSendServiceError: Error, Equatable {
    /// The request never reached a node. Nothing was sent.
    case broadcastNotSent
    /// The network may have accepted the transaction; the wallet could not find out.
    case broadcastOutcomeUnknown(txid: String)
    /// A node refused the transaction and no node holds it. Nothing was sent.
    case broadcastRejected(reason: String)
    case feeQuoteMismatch
    /// The signed transaction could not be recorded, so it was not broadcast.
    case pendingBroadcastNotRecorded
    /// The recorded transfer lost its coins to another confirmed transaction.
    case pendingTransferCannotConfirm(txid: String)
    case plannedTransactionMismatch
    /// The transfer the recorded one was meant to replace is the one that was sent.
    case replacedTransferSent(txid: String)
    /// A replacement must spend the coins of the transfer it replaces.
    case replacementDoesNotConflict
}

private extension BitcoinIndexerNetwork {
    var keyDerivationNetwork: BitcoinKeyDerivation.Network {
        switch self {
        case .mainnet:
            return .mainnet
        case .testnet:
            return .testnet
        }
    }
}
