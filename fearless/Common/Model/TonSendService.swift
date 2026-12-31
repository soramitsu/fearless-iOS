import Foundation
import BigInt
import TonAPI
import TonSwift

/// Coordinates a native TON transfer while keeping network access behind an injectable seam.
///
/// Asset/network/key/address validation is completed locally before the first remote call.
/// The exact signed BOC accepted by emulation is then broadcast without reserialization.
final class TonSendService: @unchecked Sendable {
    static let defaultMessageLifetimeSeconds: UInt64 = 120
    static let defaultRemoteTimeoutNanoseconds: UInt64 = 15_000_000_000
    /// A single Wallet V4 native transfer must never consume more than one TON in fees.
    static let defaultMaximumFeeNanotons: UInt64 = 1_000_000_000

    private let remote: TonTransferRemoteProtocol
    private let clock: @Sendable() -> UInt64
    private let messageLifetimeSeconds: UInt64
    private let remoteTimeoutNanoseconds: UInt64
    private let maximumFeeNanotons: UInt64
    private let pendingCoordinator: TonPendingIntentCoordinator

    init(
        remote: TonTransferRemoteProtocol,
        messageLifetimeSeconds: UInt64 = TonSendService.defaultMessageLifetimeSeconds,
        remoteTimeoutNanoseconds: UInt64 = TonSendService.defaultRemoteTimeoutNanoseconds,
        maximumFeeNanotons: UInt64 = TonSendService.defaultMaximumFeeNanotons,
        pendingCoordinator: TonPendingIntentCoordinator = .shared,
        clock: @escaping @Sendable() -> UInt64 = { UInt64(Date().timeIntervalSince1970) }
    ) {
        self.remote = remote
        self.messageLifetimeSeconds = messageLifetimeSeconds
        self.remoteTimeoutNanoseconds = remoteTimeoutNanoseconds
        self.maximumFeeNanotons = maximumFeeNanotons
        self.pendingCoordinator = pendingCoordinator
        self.clock = clock
    }

    private struct BuiltSignedTransfer {
        let identity: TonTransferIntentIdentity
        let intent: TonEmulationIntent
        let message: TonSignedExternalMessage
        let walletState: TonWalletRemoteState
    }

    /// A persisted transfer stays recoverable even after a full-balance token send or
    /// when an account-balance request is unavailable following restart.
    func resolveJettonWallet(
        ownerAddress: String,
        assetAddress: String,
        recipientAddress: String,
        amount: String,
        precision: Int
    ) async throws -> TonResolvedJettonWallet {
        let owner = try TonTransferTransactionBuilder.canonicalMainnetAddress(ownerAddress, basechainOnly: true)
        let asset = try TonTransferTransactionBuilder.canonicalMainnetAddress(assetAddress, basechainOnly: true)
        let recipient = try TonTransferTransactionBuilder.canonicalMainnetAddress(recipientAddress)
        _ = try TonTransferTransactionBuilder.parseAmount(amount)
        if let pending = try await pendingCoordinator.pending(senderRaw: owner),
           let jetton = pending.identity.jetton,
           jetton.recipientAddress == recipient, jetton.amount == amount,
           asset == jetton.masterAddress || asset == pending.identity.recipient {
            return TonResolvedJettonWallet(
                masterAddress: jetton.masterAddress,
                walletAddress: pending.identity.recipient
            )
        }
        return try await withRemoteTimeout(error: .recipientInspectionTimedOut) {
            try await self.remote.jettonWallet(
                ownerAddress: owner,
                assetAddress: asset,
                amount: amount,
                precision: precision
            )
        }
    }

    func estimate(_ request: TonNativeEstimateRequest) async throws -> TonEstimatedTransferTransaction {
        let (now, validUntil) = try validatedTiming(for: request)
        if request.tonConnect != nil || request.network == .testnet { try requireNetworkOrigin(request.network) }
        let intent = try TonEmulationIntent(request: request)
        let provisionalRequest = transactionRequest(
            from: request,
            sequenceNumber: 0,
            includeStateInit: false,
            validUntil: validUntil
        )

        // The preview has no access to mnemonic/private material and carries an invalid
        // signature even during local preflight.
        _ = try TonTransferTransactionBuilder.buildForFeeEstimation(
            request: provisionalRequest,
            publicKey: request.publicKey,
            now: now
        )
        try await inspectRecipients(request)

        let walletState = try await loadWalletState(senderAddress: request.senderAddress)
        let emulationMessage = try TonTransferTransactionBuilder.buildForFeeEstimation(
            request: transactionRequest(
                from: request,
                sequenceNumber: walletState.sequenceNumber,
                includeStateInit: !walletState.isInitialized,
                validUntil: validUntil
            ),
            publicKey: request.publicKey,
            now: now
        )
        let emulation = try await withRemoteTimeout(error: .emulationTimedOut) {
            try await self.remote.emulateUnsigned(
                message: emulationMessage,
                intent: intent
            )
        }
        try validateEmulation(emulation)
        return TonEstimatedTransferTransaction(
            emulationMessage: emulationMessage,
            walletState: walletState,
            emulation: emulation,
            templateCreatedAt: now
        )
    }

    /// Produces the exact short-lived quote displayed by confirmation. Unlike an advisory
    /// estimate, a submission quote is available only on the binary-reviewed send origin.
    func quote(_ request: TonNativeEstimateRequest) async throws -> TonTransferFeeQuote {
        guard let endpointOrigin = remote.reviewedSignedOperationOrigin else {
            throw TonSendServiceError.untrustedFeeQuoteEndpoint
        }
        let estimated = try await estimate(request)
        guard let feeNanotons = estimated.emulation.totalFeeNanotons else {
            throw TonSendServiceError.invalidEmulationFee
        }
        let issuedAt = clock()
        let validUntil = estimated.emulationMessage.validUntil
        guard issuedAt >= estimated.templateCreatedAt,
              issuedAt < validUntil,
              validUntil - issuedAt > TonTransferTransactionBuilder.minimumLifetimeSeconds
        else {
            throw TonSendServiceError.feeQuoteExpired
        }
        let latestQuoteExpiry = validUntil - TonTransferTransactionBuilder.minimumLifetimeSeconds
        let ageBoundExpiry = issuedAt + TonTransferFeeQuote.maximumAgeSeconds
        let expiresAt = min(latestQuoteExpiry, ageBoundExpiry)
        guard expiresAt > issuedAt else {
            throw TonSendServiceError.feeQuoteExpired
        }

        let identity = try TonTransferIntentIdentity(request: request)
        let intent = try TonEmulationIntent(request: request)
        let transaction = TonTransferTransactionRequest(
            asset: request.asset,
            network: request.network,
            senderAddress: identity.sender,
            recipientAddress: identity.recipient,
            amountNanotons: identity.amountNanotons,
            sequenceNumber: estimated.walletState.sequenceNumber,
            includeStateInit: !estimated.walletState.isInitialized,
            validUntil: validUntil,
            bounce: identity.bounce,
            comment: identity.comment,
            jetton: identity.jetton,
            tonConnect: identity.tonConnect
        )
        return try TonTransferFeeQuote(
            templateCreatedAt: estimated.templateCreatedAt,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            endpointOrigin: endpointOrigin,
            publicKey: request.publicKey,
            identity: identity,
            intent: intent,
            transactionRequest: transaction,
            walletState: estimated.walletState,
            unsignedMessage: estimated.emulationMessage,
            feeNanotons: feeNanotons,
            executionEffects: estimated.emulation.executionEffects
        )
    }

    func send(
        _ request: TonNativeSendRequest,
        feeQuote: TonTransferFeeQuote? = nil
    ) async throws -> TonSentTransferTransaction {
        #if !DEBUG
            guard request.legacyNativePrivateKey != nil else {
                throw TonSendServiceError.productionSendDisabled
            }
        #endif
        return try await performSend(
            request,
            feeQuote: feeQuote,
            requiresFeeQuote: true,
            signingCredentials: {
                TonSigningCredentials(
                    mnemonic: request.mnemonic,
                    passphrase: request.passphrase,
                    derivationPath: request.derivationPath,
                    legacyNativePrivateKey: request.legacyNativePrivateKey
                )
            }
        )
    }

    /// Submission entry point used by the wallet integration. Pending journal recovery is
    /// resolved before the closure is invoked, so a previously exposed BOC remains recoverable
    /// even when mnemonic material is temporarily unavailable.
    func send(
        _ request: TonNativeEstimateRequest,
        feeQuote: TonTransferFeeQuote?,
        legacyAccount: LegacyTonAccount? = nil,
        signingCredentials: @escaping () throws -> TonSigningCredentials
    ) async throws -> TonSentTransferTransaction {
        #if !DEBUG
            if let nativeAccount = legacyAccount {
                guard nativeAccount.publicKey == request.publicKey,
                      try TonSwift.Address.parse(nativeAccount.address).toRaw() == TonSwift.Address
                      .parse(request.senderAddress).toRaw()
                else { throw TonSendServiceError.productionSendDisabled }
            } else if request.network != .testnet || request.asset != .nativeTon {
                guard TonProductionSendReleasePolicy.production.isEnabled else {
                    throw TonSendServiceError.productionSendDisabled
                }
            }
        #endif
        return try await performSend(
            request,
            feeQuote: feeQuote,
            requiresFeeQuote: true,
            signingCredentials: {
                let credentials = try signingCredentials()
                if let legacyAccount {
                    guard let key = credentials.legacyNativePrivateKey else { throw TonSendServiceError.invalidAccount }
                    _ = try legacyAccount.validatedPrivateKey(key)
                }
                return credentials
            }
        )
    }

    #if DEBUG
        /// Explicitly test-only compatibility seam for low-level validation/timeout tests.
        /// Application integration always uses the quote-required `send` API.
        func sendUnquotedForTesting(
            _ request: TonNativeSendRequest
        ) async throws -> TonSentTransferTransaction {
            try await performSend(
                request,
                feeQuote: nil,
                requiresFeeQuote: false,
                signingCredentials: {
                    TonSigningCredentials(
                        mnemonic: request.mnemonic,
                        passphrase: request.passphrase,
                        derivationPath: request.derivationPath,
                        legacyNativePrivateKey: request.legacyNativePrivateKey
                    )
                }
            )
        }

    #endif

    private func performSend(
        _ request: any TonNativeTransferDetails,
        feeQuote: TonTransferFeeQuote?,
        requiresFeeQuote: Bool,
        signingCredentials: () throws -> TonSigningCredentials
    ) async throws -> TonSentTransferTransaction {
        let identity = try TonTransferIntentIdentity(request: request)
        if request.network == .testnet { try requireNetworkOrigin(.testnet) }
        var begun = try await pendingCoordinator.begin(identity)
        if requiresFeeQuote, let earlier = begun.earlier, try await releaseUnsent(earlier, for: identity) {
            begun = .fresh
        }
        switch begun {
        case let .retry(pending):
            try await requireStoredEndpointForRecovery(pending)
            if requiresFeeQuote {
                return try await recoverPendingWithoutRebroadcast(pending)
            }
            return try await retry(pending)
        case let .recoverDifferent(pending):
            try await requireStoredEndpointForRecovery(pending)
            return try await recoverDifferentPending(pending)
        case .fresh:
            break
        }

        if requiresFeeQuote, feeQuote == nil {
            await pendingCoordinator.abortBeforeExposure(identity)
            throw TonSendServiceError.feeQuoteRequired
        }

        let reviewed = feeQuote
        var feeQuote = feeQuote
        let built: BuiltSignedTransfer
        let emulatedPending: TonPendingSignedIntent
        do {
            if let reviewed {
                feeQuote = try await currentQuote(for: reviewed, request: request, identity: identity)
            }
            let credentials = try signingCredentials()
            let signingRequest = TonNativeSendRequest(
                asset: request.asset,
                network: request.network,
                mnemonic: credentials.mnemonic,
                passphrase: credentials.passphrase,
                derivationPath: credentials.derivationPath,
                senderAddress: request.senderAddress,
                recipientAddress: request.recipientAddress,
                amountNanotons: request.amountNanotons,
                bounce: request.bounce,
                comment: request.comment,
                legacyNativePrivateKey: credentials.legacyNativePrivateKey,
                jetton: request.jetton,
                tonConnect: request.tonConnect
            )
            built = try await buildSignedTransfer(
                signingRequest,
                identity: identity,
                feeQuote: feeQuote
            )
            try await pendingCoordinator.reserve(
                TonPendingSignedIntent(
                    identity: identity,
                    intent: built.intent,
                    message: built.message,
                    walletState: built.walletState,
                    feeQuote: feeQuote,
                    emulation: nil
                )
            )
        } catch {
            await pendingCoordinator.abortBeforeExposure(identity)
            throw error
        }

        do {
            let emulation = try await withRemoteTimeout(error: .emulationTimedOut) {
                try await self.remote.emulateSigned(
                    message: built.message,
                    intent: built.intent
                )
            }
            try validateEmulation(emulation)
            guard emulation.executionEffects == feeQuote?.executionEffects
            else { throw TonSendServiceError.feeQuoteMismatch }
            if let feeQuote,
               !feeQuote.covers(signedFeeNanotons: emulation.totalFeeNanotons) ||
               reviewed?.covers(signedFeeNanotons: emulation.totalFeeNanotons) == false {
                throw TonSendServiceError.feeChangedAfterConfirmation(
                    quoted: reviewed?.feeNanotons ?? feeQuote.feeNanotons,
                    signedEmulation: emulation.totalFeeNanotons ?? 0
                )
            }
            try await pendingCoordinator.recordEmulation(emulation, for: identity)
            emulatedPending = TonPendingSignedIntent(
                identity: identity,
                intent: built.intent,
                message: built.message,
                walletState: built.walletState,
                feeQuote: feeQuote,
                emulation: emulation
            )
        } catch {
            // A valid bearer message was already exposed to the remote. Its absence at one
            // instant cannot prove it will not be broadcast later, so retain it and fail with
            // an explicitly ambiguous outcome unless reconciliation confirms execution.
            return try await reconcileOrThrowUnknown(
                TonPendingSignedIntent(
                    identity: identity,
                    intent: built.intent,
                    message: built.message,
                    walletState: built.walletState,
                    feeQuote: feeQuote,
                    emulation: nil
                )
            )
        }
        return try await broadcastAndReconcile(emulatedPending)
    }

    /// The user has seen that this message went through, or that nobody can say whether it did.
    func acknowledgeConfirmedTransfer(
        senderAddress: String,
        identity: TonTransferIntentIdentity,
        messageHashHex: String
    ) async throws {
        guard let sender = try? TonSwift.Address.parse(senderAddress),
              sender.toRaw() == identity.sender,
              messageHashHex.utf8.count == 64,
              messageHashHex.utf8.allSatisfy({ byte in
                  (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
              })
        else {
            throw TonPendingIntentJournalError.corrupted
        }
        try await pendingCoordinator.acknowledgeSeen(
            senderRaw: identity.coordinationKey,
            identity: identity,
            messageHashHex: messageHashHex
        )
    }
}

// MARK: - Signed transfer construction

extension TonSendService {
    /// Reading the review can take longer than a quote lives. The same payment is then quoted again, before anything is
    /// signed, and goes on only if everything that the user saw still holds.
    private func currentQuote(
        for reviewed: TonTransferFeeQuote,
        request: any TonNativeTransferDetails,
        identity: TonTransferIntentIdentity
    ) async throws -> TonTransferFeeQuote {
        do {
            try reviewed.validate(at: clock(), endpointOrigin: remote.reviewedSignedOperationOrigin)
            return reviewed
        } catch TonTransferFeeQuoteError.invalidTiming {
            guard reviewed.identity == identity else { throw TonSendServiceError.feeQuoteMismatch }
        } catch {
            throw TonSendServiceError.feeQuoteMismatch
        }
        let renewed = try await quote(TonNativeEstimateRequest(
            asset: request.asset,
            network: request.network,
            publicKey: reviewed.publicKey,
            senderAddress: request.senderAddress,
            recipientAddress: request.recipientAddress,
            amountNanotons: request.amountNanotons,
            bounce: request.bounce,
            comment: request.comment,
            jetton: request.jetton,
            tonConnect: request.tonConnect
        ))
        guard renewed.identity == identity, renewed.intent == reviewed.intent,
              renewed.executionEffects == reviewed.executionEffects
        else { throw TonSendServiceError.feeQuoteMismatch }
        guard renewed.walletState == reviewed.walletState else {
            throw TonSendServiceError.walletStateChangedSinceQuote
        }
        guard reviewed.covers(signedFeeNanotons: renewed.feeNanotons) else {
            throw TonSendServiceError.feeChangedAfterConfirmation(
                quoted: reviewed.feeNanotons,
                signedEmulation: renewed.feeNanotons
            )
        }
        return renewed
    }

    private func buildSignedTransfer(
        _ request: TonNativeSendRequest,
        identity: TonTransferIntentIdentity,
        feeQuote: TonTransferFeeQuote?
    ) async throws -> BuiltSignedTransfer {
        if let feeQuote {
            return try await buildQuoteBoundSignedTransfer(
                request,
                identity: identity,
                feeQuote: feeQuote
            )
        }

        let (now, validUntil) = try validatedTiming(for: request)
        let intent = try TonEmulationIntent(request: request)
        // Validate the mnemonic/key/sender binding locally before any remote call. Keep the
        // first derived private key scoped to this synchronous preflight instead of retaining
        // it across recipient/account network suspension points.
        do {
            try { () throws in
                let account = try TonKeyDerivation.signingAccount(for: request)
                _ = try TonTransferTransactionBuilder.buildAndSign(
                    request: transactionRequest(
                        from: request,
                        sequenceNumber: 0,
                        includeStateInit: false,
                        validUntil: validUntil
                    ),
                    privateKeySeed: account.privateKey,
                    now: now
                )
            }()
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonSendServiceError.invalidAccount
        }

        try await inspectRecipients(request)
        let walletState = try await loadWalletState(senderAddress: request.senderAddress)
        let message: TonSignedExternalMessage
        do {
            // Re-derive only after all pre-signing network checks have completed so private
            // key material is live for the shortest practical synchronous signing window.
            let account = try TonKeyDerivation.signingAccount(for: request)
            message = try TonTransferTransactionBuilder.buildAndSign(
                request: transactionRequest(
                    from: request,
                    sequenceNumber: walletState.sequenceNumber,
                    includeStateInit: !walletState.isInitialized,
                    validUntil: validUntil
                ),
                privateKeySeed: account.privateKey,
                now: now
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonSendServiceError.invalidAccount
        }
        return BuiltSignedTransfer(
            identity: identity,
            intent: intent,
            message: message,
            walletState: walletState
        )
    }

    private func buildQuoteBoundSignedTransfer(
        _ request: TonNativeSendRequest,
        identity: TonTransferIntentIdentity,
        feeQuote: TonTransferFeeQuote
    ) async throws -> BuiltSignedTransfer {
        let now = clock()
        do {
            try feeQuote.validate(
                at: now,
                endpointOrigin: remote.reviewedSignedOperationOrigin
            )
        } catch TonTransferFeeQuoteError.invalidTiming {
            throw TonSendServiceError.feeQuoteExpired
        } catch {
            throw TonSendServiceError.feeQuoteMismatch
        }
        guard feeQuote.identity == identity,
              feeQuote.intent == (try TonEmulationIntent(request: request))
        else {
            throw TonSendServiceError.feeQuoteMismatch
        }

        // Validate key and sender ownership synchronously, then discard the first private-key
        // derivation before any suspension point.
        do {
            let account = try TonKeyDerivation.signingAccount(for: request)
            guard account.publicKey == feeQuote.publicKey,
                  try TonSwift.Address.parse(account.addressNonBounceable).toRaw() == identity.sender
            else {
                throw TonSendServiceError.invalidAccount
            }
        } catch let error as TonSendServiceError {
            throw error
        } catch {
            throw TonSendServiceError.invalidAccount
        }

        // Recheck mutable remote facts before signing. Any drift invalidates the visible quote.
        try await inspectRecipients(request)
        let walletState = try await loadWalletState(senderAddress: request.senderAddress)
        guard walletState == feeQuote.walletState else {
            throw TonSendServiceError.walletStateChangedSinceQuote
        }
        do {
            try feeQuote.validate(
                at: clock(),
                endpointOrigin: remote.reviewedSignedOperationOrigin
            )
        } catch TonTransferFeeQuoteError.invalidTiming {
            throw TonSendServiceError.feeQuoteExpired
        } catch {
            throw TonSendServiceError.feeQuoteMismatch
        }

        let rebuiltUnsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(
            request: feeQuote.transactionRequest,
            publicKey: feeQuote.publicKey,
            now: feeQuote.templateCreatedAt
        )
        guard rebuiltUnsigned == feeQuote.unsignedMessage else {
            throw TonSendServiceError.feeQuoteMismatch
        }

        let signedMessage: TonSignedExternalMessage
        do {
            let account = try TonKeyDerivation.signingAccount(for: request)
            signedMessage = try TonTransferTransactionBuilder.buildAndSign(
                request: feeQuote.transactionRequest,
                privateKeySeed: account.privateKey,
                now: feeQuote.templateCreatedAt
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonSendServiceError.invalidAccount
        }
        guard signedMessage.publicKey == feeQuote.publicKey,
              signedMessage.signingPayloadHashHex == feeQuote.unsignedMessage.signingPayloadHashHex,
              signedMessage.walletAddress == feeQuote.unsignedMessage.walletAddress,
              signedMessage.sequenceNumber == feeQuote.unsignedMessage.sequenceNumber,
              signedMessage.validUntil == feeQuote.unsignedMessage.validUntil,
              signedMessage.includesStateInit == feeQuote.unsignedMessage.includesStateInit
        else {
            throw TonSendServiceError.feeQuoteMismatch
        }

        return BuiltSignedTransfer(
            identity: identity,
            intent: feeQuote.intent,
            message: signedMessage,
            walletState: walletState
        )
    }
}

// MARK: - Pending transfer reconciliation and recovery

extension TonSendService {
    private func retry(_ pending: TonPendingSignedIntent) async throws -> TonSentTransferTransaction {
        var pending = pending
        do {
            if pending.confirmed {
                return try await confirmedResult(pending)
            }
            let wasConfirmed: Bool
            do {
                wasConfirmed = try await reconciled(pending)
            } catch {
                // A transport failure, timeout, or malformed/mismatched confirmation is
                // not proof of absence. Only explicit not-found responses may authorize
                // another submission of this bearer message.
                throw TonSendServiceError.broadcastOutcomeUnknown(
                    messageHashHex: pending.message.messageHashHex
                )
            }
            if wasConfirmed {
                return try await confirmedResult(pending)
            }
            guard clock() < pending.message.validUntil else {
                throw TonSendServiceError.broadcastOutcomeUnknown(
                    messageHashHex: pending.message.messageHashHex
                )
            }

            if pending.emulation == nil {
                let message = pending.message
                let intent = pending.intent
                let emulation: TonEmulationResult
                do {
                    emulation = try await withRemoteTimeout(error: .emulationTimedOut) {
                        try await self.remote.emulateSigned(
                            message: message,
                            intent: intent
                        )
                    }
                    try validateEmulation(emulation)
                    if let feeQuote = pending.feeQuote,
                       !feeQuote.covers(signedFeeNanotons: emulation.totalFeeNanotons) {
                        throw TonSendServiceError.feeChangedAfterConfirmation(
                            quoted: feeQuote.feeNanotons,
                            signedEmulation: emulation.totalFeeNanotons ?? 0
                        )
                    }
                } catch {
                    // This exact bearer BOC was already exposed during the first attempt.
                    // A retry-side emulation failure cannot make that exposure unambiguous.
                    throw TonSendServiceError.broadcastOutcomeUnknown(
                        messageHashHex: pending.message.messageHashHex
                    )
                }
                pending.emulation = emulation
                try await pendingCoordinator.recordEmulation(emulation, for: pending.identity)
            }
            return try await broadcastAndReconcile(pending)
        } catch {
            try? await pendingCoordinator.retainPending(pending)
            throw error
        }
    }

    private func requireStoredEndpointForRecovery(_ pending: TonPendingSignedIntent) async throws {
        guard let storedOrigin = pending.feeQuote?.endpointOrigin,
              let currentOrigin = remote.reviewedSignedOperationOrigin,
              storedOrigin == currentOrigin
        else {
            // `begin` moved this durable bearer to retrying. A temporary endpoint failure
            // must not strand that state or allow a new intent to replace the bearer.
            try? await pendingCoordinator.retainPending(pending)
            throw TonSendServiceError.broadcastOutcomeUnknown(
                messageHashHex: pending.message.messageHashHex
            )
        }
    }

    /// Whether the chain proves that an earlier message was not sent, and its record made way for `identity`. That
    /// needs no word from the user: nothing left the account, and what they confirm now is the only payment.
    private func releaseUnsent(
        _ earlier: TonPendingSignedIntent,
        for identity: TonTransferIntentIdentity
    ) async throws -> Bool {
        try await requireStoredEndpointForRecovery(earlier)
        let message = earlier.message
        // A clock that reads earlier than the signing was set back and can't tell; the chain's own time decides anyway.
        guard !earlier.confirmed,
              let signedAt = earlier.feeQuote?.templateCreatedAt,
              clock() > message.validUntil || clock() < signedAt,
              let current = try? await withRemoteTimeout(error: .walletStateTimedOut, operation: {
                  try await self.remote.sequenceNumber(
                      ofSenderOf: message,
                      inBlockAfter: TonRecordedMessageSettlement.proofTime(validUntil: message.validUntil)
                  )
              }),
              TonRecordedMessageSettlement.provesNotSent(
                  recorded: message.sequenceNumber,
                  inBlockPastItsTime: current
              ),
              // An account that was deleted after its first message counts from zero again: the message must be unknown too.
              let lookUp = try? await withRemoteTimeout(error: .reconciliationTimedOut, operation: {
                  try await self.remote.reconcile(message: message, intent: earlier.intent)
              }),
              lookUp == .notFound
        else { return false }
        do {
            try await pendingCoordinator.replaceUnsent(earlier, with: identity)
            return true
        } catch {
            // The record could not be removed: it stays, and the usual recovery answers.
            return false
        }
    }

    private func recoverPendingWithoutRebroadcast(
        _ pending: TonPendingSignedIntent
    ) async throws -> TonSentTransferTransaction {
        switch await settle(pending) {
        case .landed:
            return try await confirmedResult(pending)
        case .unverified:
            await pendingCoordinator.retainUnverified(pending)
            throw TonSendServiceError.priorIntentUnverified(
                identity: pending.identity,
                messageHashHex: pending.message.messageHashHex
            )
        case .unresolved:
            try? await pendingCoordinator.retainPending(pending)
            throw TonSendServiceError.broadcastOutcomeUnknown(
                messageHashHex: pending.message.messageHashHex
            )
        }
    }

    /// A message landed if the chain names it. Without that, it holds the next one for as long as it may land, a few
    /// minutes at most, or until something used its sequence number. Then the user is told that it can't be verified,
    /// since it may have gone through.
    private func settle(_ pending: TonPendingSignedIntent) async -> TonRecordedMessageSettlement {
        guard !pending.confirmed else {
            return .landed
        }
        // Never without a quote: the journal stores no message that lacks one.
        guard let signedAt = pending.feeQuote?.templateCreatedAt else {
            return .unresolved
        }
        func decide(_ lookUp: TonRecordedMessageSettlement.LookUp, current: UInt64?) -> TonRecordedMessageSettlement {
            .decide(
                lookUp: lookUp,
                validUntil: pending.message.validUntil,
                signedAt: signedAt,
                now: clock(),
                recorded: pending.message.sequenceNumber,
                current: current
            )
        }

        let first = await lookUp(pending)
        guard first == .notFound || first == .notAccepted else {
            return decide(first, current: nil)
        }
        // Read after the look-up: a message that lands in between has used its sequence number by now.
        let current = try? await loadWalletState(senderAddress: pending.message.walletAddress).sequenceNumber
        guard decide(first, current: current) == .unverified else {
            return .unresolved
        }
        // The account can be ahead of the index of messages, so ask once more before calling it unverified.
        let second = await lookUp(pending)
        return decide(second, current: current)
    }

    private func lookUp(_ pending: TonPendingSignedIntent) async -> TonRecordedMessageSettlement.LookUp {
        do {
            return try await reconciled(pending) ? .landed : .notFound
        } catch TonTransferRemoteError.transferNotAccepted {
            return .notAccepted
        } catch {
            // A transport failure or malformed response cannot authorize another bearer BOC.
            return .failed
        }
    }

    private func recoverDifferentPending(
        _ pending: TonPendingSignedIntent
    ) async throws -> TonSentTransferTransaction {
        // A prior outcome is surfaced and acknowledged before any different transfer may begin.
        // This prevents silently executing a second payment after recovery proves the first one.
        let confirmed = try await recoverPendingWithoutRebroadcast(pending)
        throw TonSendServiceError.priorIntentConfirmed(
            identity: pending.identity,
            messageHashHex: confirmed.messageHashHex
        )
    }

    private func broadcastAndReconcile(
        _ pending: TonPendingSignedIntent
    ) async throws -> TonSentTransferTransaction {
        guard clock() < pending.message.validUntil else {
            throw TonSendServiceError.broadcastOutcomeUnknown(
                messageHashHex: pending.message.messageHashHex
            )
        }
        do {
            try await withRemoteTimeout(error: .broadcastTimedOut) {
                try await self.remote.broadcast(message: pending.message)
            }
        } catch {
            // Network failure and timeout are ambiguous after bytes may have reached TonAPI.
        }
        return try await reconcileOrThrowUnknown(pending)
    }

    private func reconcileOrThrowUnknown(
        _ pending: TonPendingSignedIntent
    ) async throws -> TonSentTransferTransaction {
        if (try? await reconciled(pending)) == true {
            return try await confirmedResult(pending)
        }
        throw TonSendServiceError.broadcastOutcomeUnknown(
            messageHashHex: pending.message.messageHashHex
        )
    }

    private func reconciled(_ pending: TonPendingSignedIntent) async throws -> Bool {
        try await withRemoteTimeout(error: .reconciliationTimedOut) {
            for attempt in 0 ..< 3 {
                let result = try await self.remote.reconcile(
                    message: pending.message,
                    intent: pending.intent
                )
                if result == .confirmed {
                    return true
                }
                if attempt < 2 {
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            return false
        }
    }

    private func confirmedResult(
        _ pending: TonPendingSignedIntent
    ) async throws -> TonSentTransferTransaction {
        var pending = pending
        if pending.confirmed {
            // `begin` moves a persisted tombstone to retrying. Restore its stable pending
            // state before returning so an unacknowledged receipt remains recoverable again
            // in the same process as well as after restart.
            try await pendingCoordinator.retainPending(pending)
        } else {
            do {
                pending = try await pendingCoordinator.recordConfirmed(pending)
            } catch {
                try? await pendingCoordinator.retainPending(pending)
                throw TonSendServiceError.broadcastOutcomeUnknown(
                    messageHashHex: pending.message.messageHashHex
                )
            }
        }
        let emulation = pending.emulation ?? TonEmulationResult(
            accepted: false,
            totalFeeNanotons: nil
        )
        return TonSentTransferTransaction(
            prepared: TonPreparedTransferTransaction(
                signedMessage: pending.message,
                walletState: pending.walletState,
                emulation: emulation
            ),
            messageHashHex: pending.message.messageHashHex
        )
    }
}

// MARK: - Remote validation, timing and cancellation

extension TonSendService {
    private func inspectRecipient(_ recipientAddress: String, hasMemo: Bool) async throws {
        let memoRequired = try await withRemoteTimeout(error: .recipientInspectionTimedOut) {
            try await self.remote.recipientRequiresMemo(address: recipientAddress)
        }
        guard hasMemo || !memoRequired else {
            throw TonSendServiceError.recipientMemoRequired
        }
    }

    private func loadWalletState(senderAddress: String) async throws -> TonWalletRemoteState {
        let walletState = try await withRemoteTimeout(error: .walletStateTimedOut) {
            try await self.remote.walletState(address: senderAddress)
        }
        guard walletState.isInitialized || walletState.sequenceNumber == 0 else {
            throw TonSendServiceError.inconsistentWalletState
        }
        return walletState
    }

    private func validateEmulation(_ emulation: TonEmulationResult) throws {
        guard emulation.accepted else {
            throw TonSendServiceError.emulationRejected
        }
        guard let feeNanotons = emulation.totalFeeNanotons,
              feeNanotons > 0,
              feeNanotons <= maximumFeeNanotons
        else {
            throw TonSendServiceError.invalidEmulationFee
        }
    }

    private func validatedTiming(
        for request: TonNativeTransferDetails
    ) throws -> (now: UInt64, validUntil: UInt64) {
        try TonTransferTransactionBuilder.validateSupportedScope(
            asset: request.asset,
            network: request.network,
            jetton: request.jetton,
            tonConnect: request.tonConnect
        )
        _ = try TonEmulationIntent(request: request) // Includes the Int64 service cap.

        let now = clock()
        if let connect = request.tonConnect {
            guard connect.validUntil > now,
                  connect.validUntil - now >= TonTransferTransactionBuilder.minimumLifetimeSeconds,
                  remoteTimeoutNanoseconds > 0,
                  maximumFeeNanotons > 0 else { throw TonSendServiceError.feeQuoteExpired }
            return (now, TonTransferTransactionBuilder.tonConnectExpiration(requested: connect.validUntil, now: now))
        }
        guard now <= UInt64(UInt32.max),
              messageLifetimeSeconds >= TonTransferTransactionBuilder.minimumLifetimeSeconds,
              messageLifetimeSeconds <= TonTransferTransactionBuilder.maximumLifetimeSeconds,
              remoteTimeoutNanoseconds > 0,
              maximumFeeNanotons > 0,
              now <= UInt64(UInt32.max) - messageLifetimeSeconds
        else {
            throw TonSendServiceError.invalidClock
        }
        return (now, now + messageLifetimeSeconds)
    }

    private func transactionRequest(
        from request: TonNativeTransferDetails,
        sequenceNumber: UInt64,
        includeStateInit: Bool,
        validUntil: UInt64
    ) -> TonTransferTransactionRequest {
        TonTransferTransactionRequest(
            asset: request.asset,
            network: request.network,
            senderAddress: request.senderAddress,
            recipientAddress: request.recipientAddress,
            amountNanotons: request.amountNanotons,
            sequenceNumber: sequenceNumber,
            includeStateInit: includeStateInit,
            validUntil: validUntil,
            bounce: request.bounce,
            comment: request.comment,
            jetton: request.jetton,
            tonConnect: request.tonConnect
        )
    }

    private func withRemoteTimeout<T: Sendable>(
        error timeoutError: TonSendServiceError,
        operation: @escaping @Sendable() async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let state = TonRemoteRaceState<T>()

        return try await withTaskCancellationHandler(
            operation: {
                try await withCheckedThrowingContinuation { continuation in
                    guard state.install(continuation), !Task.isCancelled else {
                        state.resolve(.failure(CancellationError()))
                        return
                    }

                    let operationTask = Task {
                        guard state.claimOperationStart() else {
                            return
                        }
                        do {
                            state.resolve(.success(try await operation()))
                        } catch {
                            state.resolve(.failure(error))
                        }
                    }
                    let timeoutTask = Task {
                        do {
                            try await Task.sleep(nanoseconds: self.remoteTimeoutNanoseconds)
                            state.resolve(.failure(timeoutError))
                        } catch {
                            // Cancellation means another result already won the race.
                        }
                    }
                    state.registerTasks([operationTask, timeoutTask])
                }
            },
            onCancel: {
                state.resolve(.failure(CancellationError()))
            }
        )
    }
}

/// An unstructured first-result race is intentional here: structured task groups wait for
/// cancelled children before returning, so a transport that ignores cancellation could defeat
/// the deadline. This lock protects exactly-once continuation resumption and cancels the loser.
private final class TonRemoteRaceState<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var resolution: Result<Value, Error>?
    private var tasks: [Task<Void, Never>] = []
    private var operationStarted = false

    @discardableResult
    func install(_ continuation: CheckedContinuation<Value, Error>) -> Bool {
        lock.lock()
        if let resolution {
            lock.unlock()
            continuation.resume(with: resolution)
            return false
        } else {
            self.continuation = continuation
            lock.unlock()
            return true
        }
    }

    func claimOperationStart() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard resolution == nil, !operationStarted else {
            return false
        }
        operationStarted = true
        return true
    }

    func registerTasks(_ tasks: [Task<Void, Never>]) {
        lock.lock()
        if resolution == nil {
            self.tasks = tasks
            lock.unlock()
        } else {
            lock.unlock()
            tasks.forEach { $0.cancel() }
        }
    }

    func resolve(_ result: Result<Value, Error>) {
        lock.lock()
        guard resolution == nil else {
            lock.unlock()
            return
        }

        resolution = result
        let continuation = self.continuation
        self.continuation = nil
        let tasks = self.tasks
        self.tasks.removeAll()
        lock.unlock()

        tasks.forEach { $0.cancel() }
        continuation?.resume(with: result)
    }
}

extension TonSendService {
    func quoteTonConnect(_ request: TonConnectTransferRequest) async throws -> TonTransferFeeQuote {
        _ = try TonConnectTransferRequest.decodeCanonical(request.canonicalData())
        return try await quote(request.estimateRequest)
    }

    func sendTonConnect(
        _ request: TonConnectTransferRequest, feeQuote: TonTransferFeeQuote?, legacyAccount: LegacyTonAccount?,
        signingCredentials: @escaping () throws -> TonSigningCredentials
    ) async throws -> TonSentTransferTransaction {
        _ = try TonConnectTransferRequest.decodeCanonical(request.canonicalData())
        try requireNetworkOrigin(request.network)
        return try await send(
            request.estimateRequest,
            feeQuote: feeQuote,
            legacyAccount: legacyAccount,
            signingCredentials: signingCredentials
        )
    }

    /// The bridge persists its exact reply before acknowledgement. Retrying this after
    /// a crash must succeed even if the previous acknowledgement already removed the bearer.
    func acknowledgeTonConnect(request: TonConnectTransferRequest, messageHashHex: String) async throws {
        let identity = try TonTransferIntentIdentity(request: request.estimateRequest)
        guard let pending = try await pendingCoordinator.pending(senderRaw: identity.coordinationKey) else { return }
        // A newer identity can own this nonce slot only after the prior bearer was
        // acknowledged. A cached bridge reply must not disturb that newer request.
        guard pending.identity == identity else { return }
        try await pendingCoordinator.acknowledgeConfirmed(
            senderRaw: identity.coordinationKey,
            identity: identity,
            messageHashHex: messageHashHex
        )
    }

    private func requireNetworkOrigin(_ network: TonTransferNetwork) throws {
        guard let origin = remote.reviewedSignedOperationOrigin,
              let url = URL(string: origin), TonAPIClientFactory.reviewedSendNetwork(for: url) == network else {
            throw TonSendServiceError.untrustedFeeQuoteEndpoint
        }
    }

    /// A recipient that needs a memo, usually an exchange, can't tell whose payment came without one.
    private func inspectRecipients(_ request: TonNativeTransferDetails) async throws {
        if let connect = request.tonConnect {
            for message in connect.messages where message.payloadBocBase64 == nil && message.stateInitBocBase64 == nil {
                try await inspectRecipient(message.recipientAddress, hasMemo: false)
            }
        } else {
            try await inspectRecipient(
                request.jetton?.recipientAddress ?? request.recipientAddress, hasMemo: request.comment != nil
            )
        }
    }
}
