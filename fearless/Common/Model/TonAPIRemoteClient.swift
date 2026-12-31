import Foundation
import BigInt
import TonAPI
import TonSwift

enum TonTransferRemoteError: Error, Equatable {
    case invalidAccountAddress
    case invalidSequenceNumber
    case invalidFee
    case unsupportedAccountState
    case untrustedSignedOperationEndpoint
    /// The chain has a transaction for the message, but it is not the reviewed transfer: it failed, for example.
    case transferNotAccepted
}

enum TonAccountSafetyPolicy {
    static func walletIsInitialized(
        status: String,
        isWallet: Bool,
        isScam: Bool?,
        isSuspended: Bool?,
        interfaces: [String]?
    ) throws -> Bool {
        guard isScam != true, isSuspended != true else {
            throw TonTransferRemoteError.unsupportedAccountState
        }
        switch status {
        case "active":
            guard isWallet, interfaces?.contains("wallet_v4r2") == true else {
                throw TonTransferRemoteError.unsupportedAccountState
            }
            return true
        case "nonexist", "uninit":
            return false
        default:
            throw TonTransferRemoteError.unsupportedAccountState
        }
    }

    /// The sequence number in an account's raw state. Wallet V4R2 keeps it in front of its wallet ID and public key, in
    /// a cell of 321 bits. An account that holds TON and was never used has none, so its first message still has number
    /// zero. No account at all proves nothing: what sent the message held TON, so something emptied it since.
    static func sequenceNumber(inRawState state: String, of message: TonSignedExternalMessage) throws -> UInt64 {
        guard let bytes = Data(hex: state), let root = try? TonTransferTransactionBuilder.parseBoundedBoc(
            bytes,
            maximumBytes: TonTransferTransactionBuilder.maximumTonConnectBocBytes
        ) else { throw TonTransferRemoteError.unsupportedAccountState }
        if root.refs.isEmpty, message.includesStateInit { return 0 }
        var found = Set<UInt64>()
        func visit(_ cell: Cell, depth: Int) throws {
            if cell.bits.length == 321 {
                let slice = try cell.beginParse()
                let number = try slice.loadUint(bits: 32), walletID = try slice.loadUint(bits: 32)
                if walletID == UInt64(TonAddressCodec.walletId), try slice.loadBytes(32) == message.publicKey {
                    found.insert(number)
                }
            }
            guard depth < 8 else { return }
            for child in cell.refs {
                try visit(child, depth: depth + 1)
            }
        }
        try visit(root, depth: 0)
        guard found.count == 1, let number = found.first else {
            throw TonTransferRemoteError.unsupportedAccountState
        }
        return number
    }

    static func recipientRequiresMemo(
        status: String,
        isScam: Bool?,
        isSuspended: Bool?,
        memoRequired: Bool?
    ) throws -> Bool {
        guard ["active", "nonexist", "uninit"].contains(status),
              isScam != true,
              isSuspended != true
        else {
            throw TonTransferRemoteError.unsupportedAccountState
        }
        return memoRequired == true
    }
}

enum TonEmulationPolicy {
    struct ExecutionEvidence {
        let transactionSucceeded: Bool
        let transactionAborted: Bool
        let transactionDestroyed: Bool
        let transactionTypeIsOrdinary: Bool
        let traceEmulated: Bool
        let traceHasWalletV4R2Interface: Bool
        let traceChildrenAreEmpty: Bool
        let transactionAccountMatches: Bool
        let computePhasePresent: Bool
        let computePhaseSkipped: Bool
        let computePhaseSucceeded: Bool
        let computeExitCodeZero: Bool
        let actionPhasePresent: Bool
        let actionPhaseSucceeded: Bool
        let actionCountIsOne: Bool
        let skippedActionCountIsZero: Bool
        let outMessageCountIsOne: Bool
        let inboundMessageMatches: Bool
        let outboundMessageMatches: Bool
    }

    static func feeNanotons(
        _ value: Int64,
        maximum: UInt64 = TonSendService.defaultMaximumFeeNanotons
    ) throws -> UInt64 {
        guard value > 0, maximum > 0 else {
            throw TonTransferRemoteError.invalidFee
        }
        let fee = UInt64(value)
        guard fee <= maximum else {
            throw TonTransferRemoteError.invalidFee
        }
        return fee
    }

    /// What the transfer costs the sender. The transaction's own fees hold only the part of each forward fee that the
    /// sender's validators take; the rest leaves the account with the message.
    static func senderFeeNanotons(
        _ transaction: Components.Schemas.Transaction,
        sent messages: [Components.Schemas.Message],
        maximum: UInt64 = TonSendService.defaultMaximumFeeNanotons
    ) throws -> UInt64 {
        // Checked by itself first: a transaction without fees of its own was not executed.
        var total = Int64(try feeNanotons(transaction.total_fees, maximum: maximum))
        for message in messages {
            for part in [message.fwd_fee, message.ihr_fee] {
                let sum = total.addingReportingOverflow(part)
                guard part >= 0, !sum.overflow else { throw TonTransferRemoteError.invalidFee }
                total = sum.partialValue
            }
        }
        return try feeNanotons(total, maximum: maximum)
    }

    static func acceptsExecution(_ context: ExecutionEvidence) -> Bool {
        let transactionSucceeded = context.transactionSucceeded
        let transactionAborted = context.transactionAborted
        let transactionDestroyed = context.transactionDestroyed
        let transactionTypeIsOrdinary = context.transactionTypeIsOrdinary
        let traceEmulated = context.traceEmulated
        let traceHasWalletV4R2Interface = context.traceHasWalletV4R2Interface
        let traceChildrenAreEmpty = context.traceChildrenAreEmpty
        let transactionAccountMatches = context.transactionAccountMatches
        let computePhasePresent = context.computePhasePresent
        let computePhaseSkipped = context.computePhaseSkipped
        let computePhaseSucceeded = context.computePhaseSucceeded
        let computeExitCodeZero = context.computeExitCodeZero
        let actionPhasePresent = context.actionPhasePresent
        let actionPhaseSucceeded = context.actionPhaseSucceeded
        let actionCountIsOne = context.actionCountIsOne
        let skippedActionCountIsZero = context.skippedActionCountIsZero
        let outMessageCountIsOne = context.outMessageCountIsOne
        let inboundMessageMatches = context.inboundMessageMatches
        let outboundMessageMatches = context.outboundMessageMatches

        return transactionSucceeded &&
            !transactionAborted &&
            !transactionDestroyed &&
            transactionTypeIsOrdinary &&
            traceEmulated &&
            traceHasWalletV4R2Interface &&
            traceChildrenAreEmpty &&
            transactionAccountMatches &&
            computePhasePresent &&
            !computePhaseSkipped &&
            computePhaseSucceeded &&
            computeExitCodeZero &&
            actionPhasePresent &&
            actionPhaseSucceeded &&
            actionCountIsOne &&
            skippedActionCountIsZero &&
            outMessageCountIsOne &&
            inboundMessageMatches &&
            outboundMessageMatches
    }

    static func acceptsRisk(
        eventIsScam: Bool,
        eventInProgress: Bool,
        transfersAllRemainingBalance: Bool,
        tonRiskWithinIntent: Bool,
        hasJettonRisk: Bool,
        hasNFTRisk: Bool
    ) -> Bool {
        !eventIsScam &&
            !eventInProgress &&
            !transfersAllRemainingBalance &&
            tonRiskWithinIntent &&
            !hasJettonRisk &&
            !hasNFTRisk
    }
}

/// Production TON API adapter. A successful emulation must execute cleanly and must not
/// introduce transfer-all, Jetton, or NFT risk beyond the signed native TON message.
final class TonAPIRemoteClient: TonTransferRemoteProtocol, @unchecked Sendable {
    private let client: any APIProtocol
    private let signedOperationsAllowed: Bool
    private let signedOperationOrigin: String?

    var reviewedSignedOperationOrigin: String? {
        signedOperationOrigin
    }

    init(client: any APIProtocol) {
        self.client = client
        signedOperationsAllowed = false
        signedOperationOrigin = nil
    }

    private init(
        client: any APIProtocol,
        signedOperationsAllowed: Bool,
        signedOperationOrigin: String?
    ) {
        self.client = client
        self.signedOperationsAllowed = signedOperationsAllowed
        self.signedOperationOrigin = signedOperationOrigin
    }

    #if DEBUG
        init(trustedTestClient client: any APIProtocol) {
            self.client = client
            signedOperationsAllowed = true
            signedOperationOrigin = TonAPIClientFactory.canonicalAuthenticatedOrigin.absoluteString
        }
    #endif

    convenience init(
        factory: TonAPIClientFactory,
        configuration: URLSessionConfiguration? = nil
    ) {
        let isReviewedOrigin = TonAPIClientFactory.isReviewedProductionSendServerURL(factory.serverURL) &&
            factory.hasReviewedProductionSendCredential
        self.init(
            client: factory.tonAPIClient(configuration: configuration),
            signedOperationsAllowed: isReviewedOrigin,
            signedOperationOrigin: isReviewedOrigin ? factory.serverURL.absoluteString : nil
        )
    }

    func jettonWallet(
        ownerAddress: String,
        assetAddress: String,
        amount: String,
        precision: Int
    ) async throws -> TonResolvedJettonWallet {
        try requireTrustedSignedOperationEndpoint()
        let requested = try TonTransferTransactionBuilder.parseAmount(amount)
        let owner = try TonTransferTransactionBuilder.canonicalMainnetAddress(ownerAddress, basechainOnly: true)
        let selected = try TonTransferTransactionBuilder.canonicalMainnetAddress(assetAddress, basechainOnly: true)
        let balances = try await client.getAccountJettonsBalances(.init(path: .init(account_id: owner))).ok.body.json
            .balances
        let matching = balances.filter { balance in
            addressesMatch(balance.jetton.address, selected) || addressesMatch(balance.wallet_address.address, selected)
        }
        guard matching.count == 1, let balance = matching.first,
              !balance.wallet_address.is_scam, balance.jetton.decimals == precision,
              let available = BigUInt(balance.balance), requested <= available,
              balance.lock == nil || balance.lock?.amount == "0"
        else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        let master = try TonTransferTransactionBuilder.canonicalMainnetAddress(
            balance.jetton.address,
            basechainOnly: true
        )
        let wallet = try TonTransferTransactionBuilder.canonicalMainnetAddress(
            balance.wallet_address.address,
            basechainOnly: true
        )
        guard master != wallet, owner != wallet else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        return TonResolvedJettonWallet(masterAddress: master, walletAddress: wallet)
    }

    func walletState(address: String) async throws -> TonWalletRemoteState {
        async let accountOutput = client.getAccount(
            .init(path: .init(account_id: address))
        )
        async let sequenceOutput = client.getAccountSeqno(
            .init(path: .init(account_id: address))
        )

        let account = try await accountOutput.ok.body.json
        let sequenceNumber = try await sequenceOutput.ok.body.json.seqno
        guard sequenceNumber >= 0 else {
            throw TonTransferRemoteError.invalidSequenceNumber
        }

        do {
            guard try TonSwift.Address.parse(account.address) == TonSwift.Address.parse(address) else {
                throw TonTransferRemoteError.invalidAccountAddress
            }
        } catch let error as TonTransferRemoteError {
            throw error
        } catch {
            throw TonTransferRemoteError.invalidAccountAddress
        }

        let isInitialized = try TonAccountSafetyPolicy.walletIsInitialized(
            status: account.status,
            isWallet: account.is_wallet,
            isScam: account.is_scam,
            isSuspended: account.is_suspended,
            interfaces: account.interfaces
        )

        return TonWalletRemoteState(
            sequenceNumber: UInt64(sequenceNumber),
            isInitialized: isInitialized
        )
    }

    func recipientRequiresMemo(address: String) async throws -> Bool {
        let account = try await client.getAccount(
            .init(path: .init(account_id: address))
        ).ok.body.json
        guard addressesMatch(account.address, address) else {
            throw TonTransferRemoteError.invalidAccountAddress
        }
        return try TonAccountSafetyPolicy.recipientRequiresMemo(
            status: account.status,
            isScam: account.is_scam,
            isSuspended: account.is_suspended,
            memoRequired: account.memo_required
        )
    }

    func emulateUnsigned(
        message: TonUnsignedEmulationMessage,
        intent: TonEmulationIntent
    ) async throws -> TonEmulationResult {
        let output = try await client.emulateMessageToTrace(
            .init(
                query: .init(ignore_signature_check: true),
                body: .json(.init(boc: message.bocBase64))
            )
        )
        let trace = try output.ok.body.json
        let feeNanotons = try TonEmulationPolicy.senderFeeNanotons(trace.transaction, sent: sentMessages(trace))
        let effects = intent.tonConnect == nil ? nil : try await tonConnectEffects(
            bocBase64: message.bocBase64,
            unsigned: true
        )
        return TonEmulationResult(
            accepted: executionAccepted(
                trace: trace,
                intent: intent,
                externalMessageBoc: message.boc
            ),
            totalFeeNanotons: feeNanotons,
            executionEffects: effects
        )
    }

    func emulateSigned(
        message: TonSignedExternalMessage,
        intent: TonEmulationIntent
    ) async throws -> TonEmulationResult {
        try requireTrustedSignedOperationEndpoint()
        try requireReviewedNetwork(intent)
        let output = try await client.emulateMessageToWallet(
            .init(
                body: .json(
                    .init(boc: message.bocBase64)
                )
            )
        )
        let consequences = try output.ok.body.json
        let transaction = consequences.trace.transaction
        let risk = consequences.risk
        let feeNanotons = try TonEmulationPolicy.senderFeeNanotons(transaction, sent: sentMessages(consequences.trace))
        if intent.tonConnect != nil {
            let effects = try await tonConnectEffects(bocBase64: message.bocBase64, unsigned: false)
            let accepted = executionAccepted(
                trace: consequences.trace,
                intent: intent,
                externalMessageBoc: message.boc
            ) &&
                !consequences.event.is_scam && !consequences.event.in_progress &&
                addressesMatch(consequences.event.account.address, intent.senderAddress) &&
                tonConnectRiskMatches(risk, effects: effects, intent: intent)
            return TonEmulationResult(accepted: accepted, totalFeeNanotons: feeNanotons, executionEffects: effects)
        }
        let accepted = executionAccepted(
            trace: consequences.trace,
            intent: intent,
            externalMessageBoc: message.boc
        ) && TonEmulationPolicy.acceptsRisk(
            eventIsScam: consequences.event.is_scam,
            eventInProgress: consequences.event.in_progress,
            transfersAllRemainingBalance: risk.transfer_all_remaining_balance,
            tonRiskWithinIntent: risk.ton >= 0 && risk.ton <= intent.amountNanotons,
            hasJettonRisk: !jettonRiskMatches(risk.jettons, intent: intent),
            hasNFTRisk: !risk.nfts.isEmpty
        ) && addressesMatch(consequences.event.account.address, intent.senderAddress) &&
            jettonEventMatches(consequences.event, intent: intent)

        return TonEmulationResult(
            accepted: accepted,
            totalFeeNanotons: feeNanotons
        )
    }

    func broadcast(message: TonSignedExternalMessage) async throws {
        try requireTrustedSignedOperationEndpoint()
        let output = try await client.sendBlockchainMessage(
            .init(
                body: .json(
                    .init(boc: message.bocBase64)
                )
            )
        )
        _ = try output.ok
    }

    func reconcile(
        message: TonSignedExternalMessage,
        intent: TonEmulationIntent
    ) async throws -> TonReconciliationResult {
        try requireTrustedSignedOperationEndpoint()
        try requireReviewedNetwork(intent)
        let output = try await client.getBlockchainTransactionByMessageHash(
            .init(path: .init(msg_id: message.messageHashHex))
        )
        switch output {
        case let .ok(ok):
            let transaction = try ok.body.json
            guard transactionAccepted(
                transaction,
                sent: transaction.out_msgs,
                intent: intent,
                externalMessageBoc: message.boc
            ) else {
                throw TonTransferRemoteError.transferNotAccepted
            }
            return .confirmed
        case let .default(statusCode, _):
            guard statusCode == 404 else {
                throw TonTransferRemoteError.unsupportedAccountState
            }
            return .notFound
        }
    }

    /// Reads the account as one named block of the masterchain holds it. The service's usual answers don't say which
    /// block they come from, so one of them can be older than the message.
    func sequenceNumber(
        ofSenderOf message: TonSignedExternalMessage,
        inBlockAfter time: UInt64
    ) async throws -> UInt64? {
        try requireTrustedSignedOperationEndpoint()
        let head = try await client.getBlockchainMasterchainHead().ok.body.json
        guard head.workchain_id == -1, head.gen_utime > 0 else {
            throw TonTransferRemoteError.unsupportedAccountState
        }
        guard UInt64(head.gen_utime) > time else { return nil }
        let block = [
            String(head.workchain_id), head.shard, String(head.seqno), head.root_hash, head.file_hash
        ].joined(separator: ",")
        let answer = try await client.getRawAccountState(.init(
            path: .init(account_id: TonSwift.Address.parse(message.walletAddress).toRaw()),
            query: .init(target_block: "(\(block))")
        )).ok.body.json
        guard answer.id.workchain == -1, answer.id.seqno == Int(head.seqno),
              answer.id.root_hash.lowercased() == head.root_hash.lowercased(),
              answer.id.file_hash.lowercased() == head.file_hash.lowercased()
        else { throw TonTransferRemoteError.unsupportedAccountState }
        return try TonAccountSafetyPolicy.sequenceNumber(inRawState: answer.state, of: message)
    }
}

// MARK: - Remote response and transaction verification

extension TonAPIRemoteClient {
    private func requireReviewedNetwork(_ intent: TonEmulationIntent) throws {
        guard let origin = signedOperationOrigin, let url = URL(string: origin),
              TonAPIClientFactory.reviewedSendNetwork(for: url) == intent.network else {
            throw TonTransferRemoteError.untrustedSignedOperationEndpoint
        }
    }

    private func requireTrustedSignedOperationEndpoint() throws {
        guard signedOperationsAllowed else {
            throw TonTransferRemoteError.untrustedSignedOperationEndpoint
        }
    }

    private func executionAccepted(
        trace: Components.Schemas.Trace,
        intent: TonEmulationIntent,
        externalMessageBoc: Data
    ) -> Bool {
        if intent.tonConnect != nil {
            return trace.emulated == true && trace.interfaces.contains("wallet_v4r2") &&
                linkedChildrenAccepted(trace, intent: intent) &&
                transactionAccepted(
                    trace.transaction,
                    sent: sentMessages(trace),
                    intent: intent,
                    externalMessageBoc: externalMessageBoc
                )
        }
        let transaction = trace.transaction
        let sent = sentMessages(trace)
        let computePhase = transaction.compute_phase
        let actionPhase = transaction.action_phase
        let accepted = TonEmulationPolicy.acceptsExecution(.init(
            transactionSucceeded: transaction.success,
            transactionAborted: transaction.aborted,
            transactionDestroyed: transaction.destroyed,
            transactionTypeIsOrdinary: transaction.transaction_type == .TransOrd,
            traceEmulated: trace.emulated == true,
            traceHasWalletV4R2Interface: trace.interfaces.contains("wallet_v4r2"),
            // TonAPI omits `children` when empty in some valid responses.
            traceChildrenAreEmpty: linkedChildrenAccepted(trace, intent: intent),
            transactionAccountMatches: addressesMatch(
                transaction.account.address,
                intent.senderAddress
            ) && transaction.account.is_wallet && !transaction.account.is_scam,
            computePhasePresent: computePhase != nil,
            computePhaseSkipped: computePhase?.skipped ?? true,
            computePhaseSucceeded: computePhase?.success == true,
            computeExitCodeZero: computePhase?.exit_code == 0,
            actionPhasePresent: actionPhase != nil,
            actionPhaseSucceeded: actionPhase?.success == true,
            actionCountIsOne: actionPhase?.total_actions == 1,
            skippedActionCountIsZero: actionPhase?.skipped_actions == 0,
            outMessageCountIsOne: sent.count == 1,
            inboundMessageMatches: inboundMessageMatches(
                transaction.in_msg,
                senderAddress: intent.senderAddress,
                externalMessageBoc: externalMessageBoc
            ),
            outboundMessageMatches: outboundMessageMatches(
                sent.first,
                intent: intent
            )
        ))
        return accepted
    }

    private func jettonRiskMatches(_ risks: [Components.Schemas.JettonQuantity], intent: TonEmulationIntent) -> Bool {
        guard let jetton = intent.jetton else { return risks.isEmpty }
        guard risks.count == 1, let risk = risks.first else { return false }
        return risk.quantity == jetton.amount && !risk.wallet_address.is_scam &&
            addressesMatch(risk.wallet_address.address, intent.recipientAddress) &&
            addressesMatch(risk.jetton.address, jetton.masterAddress)
    }

    private func jettonEventMatches(_ event: Components.Schemas.AccountEvent, intent: TonEmulationIntent) -> Bool {
        guard let jetton = intent.jetton else { return true }
        let transfers = event.actions.filter { $0.JettonTransfer != nil }
        guard transfers.count == 1, let action = transfers.first, action.status == .ok,
              let transfer = action.JettonTransfer else { return false }
        return transfer.amount == jetton.amount && transfer.refund == nil && transfer.encrypted_comment == nil &&
            transfer.sender?.is_scam == false && transfer.recipient?.is_scam == false &&
            addressesMatch(transfer.sender?.address, intent.senderAddress) &&
            addressesMatch(transfer.recipient?.address, jetton.recipientAddress) &&
            addressesMatch(transfer.senders_wallet, intent.recipientAddress) &&
            addressesMatch(transfer.jetton.address, jetton.masterAddress)
    }

    /// Delivered native transfers and TEP-74 transfers have child transactions. Bind
    /// every returned child to one unique internal message of its parent, with bounded
    /// depth/size: to the copy in the parent's list when there is one, else to the parent's
    /// address, time and number of actions. A token notification to an uninitialized owner may
    /// skip computation; token delivery itself must still appear as the exact successful Jetton event.
    private func linkedChildrenAccepted(_ trace: Components.Schemas.Trace, intent: TonEmulationIntent) -> Bool {
        if intent.jetton != nil, trace.children?.isEmpty != false { return false }
        var count = 0
        func visit(_ parent: Components.Schemas.Trace, depth: Int) -> Bool {
            let children = parent.children ?? []
            guard depth <= 8, children.count <= 16 else { return false }
            var consumed = Set<Int64>()
            let listed = parent.transaction.out_msgs
            guard children.isEmpty ||
                sentMessages(parent).count <= Int(parent.transaction.action_phase?.total_actions ?? 0)
            else { return false }
            for child in children {
                count += 1
                let transaction = child.transaction
                guard count <= 32, child.emulated == true, !transaction.destroyed,
                      transaction.transaction_type == .TransOrd, !transaction.account.is_scam,
                      let inbound = transaction.in_msg, inbound.msg_type == .int_msg,
                      inbound.value >= 0, inbound.destination?.is_scam == false,
                      addressesMatch(inbound.destination?.address, transaction.account.address),
                      addressesMatch(inbound.source?.address, parent.transaction.account.address),
                      inbound.created_lt > parent.transaction.lt ||
                      listed.contains(where: { $0.created_lt == inbound.created_lt }),
                      consumed.insert(inbound.created_lt).inserted,
                      listed.filter({ $0.created_lt == inbound.created_lt }).allSatisfy({ outbound in
                          outbound.msg_type == .int_msg && outbound.value == inbound.value &&
                              outbound.bounce == inbound.bounce && outbound.bounced == inbound.bounced &&
                              outbound.raw_body?.lowercased() == inbound.raw_body?.lowercased() &&
                              outbound._init == inbound._init &&
                              addressesMatch(outbound.source?.address, parent.transaction.account.address) &&
                              addressesMatch(outbound.destination?.address, transaction.account.address)
                      }) else { return false }
                let target = intent.jetton?.recipientAddress ?? intent.recipientAddress
                let value = intent.jetton == nil ? intent.amountNanotons : 1
                let connectReceipt = intent.tonConnect?.messages.contains { message in
                    !message.bounce && Int64(message.amountNanotons) == inbound.value &&
                        addressesMatch(message.recipientAddress, transaction.account.address)
                } == true
                let uninitializedReceipt = transaction.compute_phase?.skipped == true &&
                    !inbound.bounce && !inbound.bounced &&
                    (
                        (inbound.value == value && addressesMatch(transaction.account.address, target)) ||
                            connectReceipt
                    ) &&
                    transaction.out_msgs.isEmpty &&
                    child.children?.isEmpty != false
                guard (transaction.success && !transaction.aborted) || uninitializedReceipt,
                      visit(child, depth: depth + 1) else { return false }
            }
            return true
        }
        return visit(trace, depth: 0)
    }

    private func transactionAccepted(
        _ transaction: Components.Schemas.Transaction,
        sent: [Components.Schemas.Message],
        intent: TonEmulationIntent,
        externalMessageBoc: Data
    ) -> Bool {
        let computePhase = transaction.compute_phase
        let actionPhase = transaction.action_phase
        return transaction.success &&
            !transaction.aborted &&
            !transaction.destroyed &&
            transaction.transaction_type == .TransOrd &&
            addressesMatch(transaction.account.address, intent.senderAddress) &&
            transaction.account.is_wallet &&
            !transaction.account.is_scam &&
            computePhase != nil &&
            computePhase?.skipped == false &&
            computePhase?.success == true &&
            computePhase?.exit_code == 0 &&
            actionPhase?.success == true &&
            actionPhase?.total_actions == Int32(intent.tonConnect?.messages.count ?? 1) &&
            actionPhase?.skipped_actions == 0 &&
            sent.count == (intent.tonConnect?.messages.count ?? 1) &&
            inboundMessageMatches(
                transaction.in_msg,
                senderAddress: intent.senderAddress,
                externalMessageBoc: externalMessageBoc
            ) &&
            outboundMessagesMatch(sent, intent: intent)
    }

    private func inboundMessageMatches(
        _ message: Components.Schemas.Message?,
        senderAddress: String,
        externalMessageBoc: Data
    ) -> Bool {
        guard let message,
              message.msg_type == .ext_in_msg,
              message.source == nil,
              message.destination?.is_scam == false,
              addressesMatch(message.destination?.address, senderAddress),
              let expectedBodyHash = externalMessageBodyHashHex(externalMessageBoc)
        else {
            return false
        }
        return rawBodyMatches(message.raw_body, expectedHashHex: expectedBodyHash)
    }

    private func outboundMessageMatches(
        _ message: Components.Schemas.Message?,
        intent: TonEmulationIntent
    ) -> Bool {
        guard let message,
              message.msg_type == .int_msg,
              message.ihr_disabled,
              message.bounce == intent.bounce,
              !message.bounced,
              message.value == intent.amountNanotons,
              message.ihr_fee >= 0,
              message.fwd_fee >= 0,
              message.source?.is_scam == false,
              message.destination?.is_scam == false,
              addressesMatch(message.source?.address, intent.senderAddress),
              addressesMatch(message.destination?.address, intent.recipientAddress)
        else {
            return false
        }
        return sentBodyMatches(message.raw_body, expectedHashHex: intent.messageBodyHashHex)
    }

    /// TonAPI leaves `raw_body` out for a message with an empty body, which is what a plain transfer sends.
    private func sentBodyMatches(_ rawBody: String?, expectedHashHex: String) -> Bool {
        guard rawBody == nil else { return rawBodyMatches(rawBody, expectedHashHex: expectedHashHex) }
        return (try? TonTransferTransactionBuilder.messageBodyHashHex(comment: nil)) == expectedHashHex.lowercased()
    }

    /// The messages the traced transaction sent, in order. TonAPI moves each delivered one out of `out_msgs`: it is
    /// then only the inbound message of the child transaction it caused. A transaction read on its own lists them all.
    private func sentMessages(_ trace: Components.Schemas.Trace) -> [Components.Schemas.Message] {
        let listed = trace.transaction.out_msgs
        let delivered = (trace.children ?? []).compactMap(\.transaction.in_msg).filter { inbound in
            !listed.contains { $0.created_lt == inbound.created_lt }
        }
        return (listed + delivered).sorted { $0.created_lt < $1.created_lt }
    }

    private func externalMessageBodyHashHex(_ boc: Data) -> String? {
        guard let root = try? TonTransferTransactionBuilder.parseBoundedBoc(
            boc,
            maximumBytes: TonTransferTransactionBuilder.maximumTonConnectBocBytes
        ),
            let message = try? Message.loadFrom(slice: root.beginParse())
        else {
            return nil
        }
        return message.body.hash().hexString()
    }

    private func rawBodyMatches(_ rawBody: String?, expectedHashHex: String) -> Bool {
        guard let rawBody,
              !rawBody.isEmpty,
              rawBody.count.isMultiple(of: 2),
              !rawBody.hasPrefix("0x"),
              rawBody.unicodeScalars.allSatisfy(Self.isHexScalar),
              let data = Data(hex: rawBody),
              let root = try? TonTransferTransactionBuilder.parseBoundedBoc(
                  data,
                  maximumBytes: TonTransferTransactionBuilder.maximumTonConnectBocBytes
              )
        else {
            return false
        }
        return root.hash().hexString().lowercased() == expectedHashHex.lowercased()
    }

    private static func isHexScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 48 ... 57, 65 ... 70, 97 ... 102:
            return true
        default:
            return false
        }
    }

    private func addressesMatch(_ actual: String?, _ expected: String) -> Bool {
        guard let actual,
              let actualAddress = try? TonSwift.Address.parse(actual),
              let expectedAddress = try? TonSwift.Address.parse(expected)
        else {
            return false
        }
        return actualAddress == expectedAddress
    }
}

private extension Array {
    var only: Element? {
        count == 1 ? self[0] : nil
    }
}

/// Exact predicted actions are retained with the visible quote. Hashes, timestamps and
/// transaction IDs of the enclosing event are excluded because signed emulation changes them.
struct TonConnectExecutionEffects: Equatable, Sendable {
    let actionsData: Data

    init(actionsData: Data) throws {
        guard !actionsData.isEmpty, actionsData.count <= 128 * 1024 else { throw TonSendServiceError.emulationRejected }
        let actions = try JSONDecoder().decode([Components.Schemas.Action].self, from: actionsData)
        guard (1 ... 64).contains(actions.count), actions.allSatisfy({ action in
            guard action.status == .ok, action.simple_preview.accounts.allSatisfy({ !$0.is_scam }),
                  let encoded = try? JSONEncoder().encode(action),
                  let object = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return false }
            return object.keys.filter { $0 != "status" && $0 != "simple_preview" }.count == 1
        }) else { throw TonSendServiceError.emulationRejected }
        self.actionsData = actionsData
    }

    init(actions: [Components.Schemas.Action]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try self.init(actionsData: encoder.encode(actions))
    }

    var descriptions: [String] {
        guard let actions = try? JSONDecoder().decode([Components.Schemas.Action].self, from: actionsData)
        else { return [] }
        return actions.map { action in
            let preview = action.simple_preview
            return [preview.name, preview.value, preview.description].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

extension TonAPIRemoteClient {
    private func tonConnectEffects(bocBase64: String, unsigned: Bool) async throws -> TonConnectExecutionEffects {
        let output = try await client.emulateMessageToEvent(.init(
            query: .init(ignore_signature_check: unsigned),
            headers: .init(Accept_hyphen_Language: "en"),
            body: .json(.init(boc: bocBase64))
        ))
        let event = try output.ok.body.json
        guard !event.is_scam, !event.in_progress else { throw TonSendServiceError.emulationRejected }
        return try TonConnectExecutionEffects(actions: event.actions)
    }

    private func outboundMessagesMatch(_ messages: [Components.Schemas.Message], intent: TonEmulationIntent) -> Bool {
        guard let connect = intent.tonConnect else {
            return messages.count == 1 && outboundMessageMatches(messages.first, intent: intent)
        }
        guard messages.count == connect.messages.count else { return false }
        return zip(messages, connect.messages).allSatisfy { actual, expected in
            guard actual.msg_type == .int_msg, actual.ihr_disabled, !actual.bounced,
                  actual.bounce == expected.bounce, actual.value == Int64(expected.amountNanotons),
                  actual.ihr_fee >= 0, actual.fwd_fee >= 0,
                  actual.source?.is_scam == false, actual.destination?.is_scam == false,
                  addressesMatch(actual.source?.address, connect.senderAddress),
                  addressesMatch(actual.destination?.address, expected.recipientAddress),
                  let bodyHash = try? expected.payloadBocBase64
                  .map({ try TonTransferTransactionBuilder.tonConnectBoc($0).hash }) ?? TonTransferTransactionBuilder
                  .messageBodyHashHex(comment: nil),
                  sentBodyMatches(actual.raw_body, expectedHashHex: bodyHash) else { return false }
            if let stateHash = expected.stateInitHashHex {
                guard let actualState = actual._init?.boc else { return false }
                let candidates = [Data(base64Encoded: actualState), Data(hex: actualState)].compactMap { $0 }
                guard candidates.contains(where: { bytes in
                    guard let root = try? TonTransferTransactionBuilder.parseBoundedBoc(
                        bytes,
                        maximumBytes: TonTransferTransactionBuilder.maximumTonConnectBocBytes
                    ) else { return false }
                    return root.hash().hexString().lowercased() == stateHash
                }) else { return false }
            } else if actual._init != nil { return false }
            return true
        }
    }

    /// Every additional asset debit reported by signed emulation must appear as a
    /// successful action in the immutable effects reviewed on the previous screen.
    private func tonConnectRiskMatches(
        _ risk: Components.Schemas.Risk,
        effects: TonConnectExecutionEffects,
        intent: TonEmulationIntent
    ) -> Bool {
        guard !risk.transfer_all_remaining_balance, risk.ton >= 0, risk.ton <= intent.amountNanotons,
              let actions = try? JSONDecoder().decode([Components.Schemas.Action].self, from: effects.actionsData)
        else { return false }
        var jettonAmounts: [String: BigUInt] = [:]
        var nftAddresses = Set<String>()
        for action in actions {
            if let transfer = action.JettonTransfer, addressesMatch(transfer.sender?.address, intent.senderAddress),
               let amount = BigUInt(transfer.amount),
               let master = try? TonSwift.Address.parse(transfer.jetton.address).toRaw() {
                jettonAmounts[master, default: BigUInt(0)] += amount
            }
            if let burn = action.JettonBurn, addressesMatch(burn.sender.address, intent.senderAddress),
               let amount = BigUInt(burn.amount),
               let master = try? TonSwift.Address.parse(burn.jetton.address).toRaw() {
                jettonAmounts[master, default: BigUInt(0)] += amount
            }
            if let swap = action.JettonSwap, addressesMatch(swap.user_wallet.address, intent.senderAddress),
               let amount = BigUInt(swap.amount_in), let masterValue = swap.jetton_master_in?.address,
               let master = try? TonSwift.Address.parse(masterValue).toRaw() {
                jettonAmounts[master, default: BigUInt(0)] += amount
            }
            if let transfer = action.NftItemTransfer, addressesMatch(transfer.sender?.address, intent.senderAddress),
               let address = try? TonSwift.Address.parse(transfer.nft).toRaw() { nftAddresses.insert(address) }
        }
        var debits: [String: BigUInt] = [:]
        for item in risk.jettons {
            guard !item.wallet_address.is_scam, let amount = BigUInt(item.quantity),
                  let master = try? TonSwift.Address.parse(item.jetton.address).toRaw() else { return false }
            debits[master, default: BigUInt(0)] += amount
        }
        guard debits.allSatisfy({ master, amount in amount <= jettonAmounts[master, default: BigUInt(0)] })
        else { return false }
        return risk.nfts.allSatisfy { item in
            guard let raw = try? TonSwift.Address.parse(item.address).toRaw() else { return false }
            return nftAddresses.contains(raw)
        }
    }
}
