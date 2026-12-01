import Foundation
import SSFModels
import SSFExtrinsicKit
import SSFUtils
import BigInt
import TonSwift

private final class TonTransferFeeQuoteStore: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var pendingIdentity: TonTransferIntentIdentity?
    private var quote: TonTransferFeeQuote?
    private var readyForSubmission = false

    func begin(identity: TonTransferIntentIdentity) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        generation = generation == UInt64.max ? 1 : generation + 1
        pendingIdentity = identity
        quote = nil
        readyForSubmission = false
        return generation
    }

    func commit(
        _ quote: TonTransferFeeQuote,
        identity: TonTransferIntentIdentity,
        generation expectedGeneration: UInt64,
        readyForSubmission: Bool
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expectedGeneration,
              pendingIdentity == identity,
              quote.identity == identity
        else {
            return false
        }
        self.quote = quote
        self.readyForSubmission = readyForSubmission
        return true
    }

    func fail(generation expectedGeneration: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expectedGeneration else { return }
        pendingIdentity = nil
        quote = nil
        readyForSubmission = false
    }

    func activate(presentationID: String, fee: BigUInt) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let quote,
              quote.quoteIDHex == presentationID,
              fee == BigUInt(quote.requiredTonNanotons),
              pendingIdentity == quote.identity
        else {
            return false
        }
        readyForSubmission = true
        return true
    }

    func consume(identity: TonTransferIntentIdentity) -> TonTransferFeeQuote? {
        lock.lock()
        defer { lock.unlock() }
        guard pendingIdentity == identity,
              quote?.identity == identity,
              readyForSubmission
        else {
            return nil
        }
        let result = quote
        pendingIdentity = nil
        quote = nil
        readyForSubmission = false
        return result
    }

    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        generation = generation == UInt64.max ? 1 : generation + 1
        pendingIdentity = nil
        quote = nil
        readyForSubmission = false
    }
}

final class TonTransferService: TransferServiceProtocol {
    private struct PreparedFeePresentation {
        let fee: BigUInt
        let presentationID: String
    }

    private struct ResolvedTransfer {
        let publicKey: Data
        let senderAddress: String
        let recipientAddress: String
        let amountNanotons: String
        let bounce: Bool
        let jetton: TonJettonTransferDetails?

        var request: TonNativeEstimateRequest {
            TonNativeEstimateRequest(
                asset: jetton.map { .jetton(masterAddress: $0.masterAddress) } ?? .nativeTon,
                publicKey: publicKey,
                senderAddress: senderAddress,
                recipientAddress: recipientAddress,
                amountNanotons: amountNanotons,
                bounce: bounce,
                jetton: jetton
            )
        }
    }

    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let sendService: TonSendService
    private let mnemonicProvider: UniversalWalletMnemonicProviding
    private let feeQuoteStore = TonTransferFeeQuoteStore()
    private var feeTask: Task<Void, Never>?

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        remote: TonTransferRemoteProtocol,
        mnemonicProvider: UniversalWalletMnemonicProviding = KeychainUniversalWalletMnemonicProvider(),
        pendingCoordinator: TonPendingIntentCoordinator = .shared,
        clock: @escaping @Sendable() -> UInt64 = { UInt64(Date().timeIntervalSince1970) }
    ) {
        self.wallet = wallet
        self.chain = chain
        self.mnemonicProvider = mnemonicProvider
        sendService = TonSendService(
            remote: remote,
            pendingCoordinator: pendingCoordinator,
            clock: clock
        )
    }

    func estimateFee(for transfer: Transfer) async throws -> BigUInt {
        // This compatibility API may calculate a fee, but it must never authorize a send.
        // Only the typed listener path exposes the opaque quote ID that the rendered UI can
        // acknowledge before submission.
        try await prepareFee(for: transfer, readyForSubmission: false).fee
    }

    private func prepareFee(
        for transfer: Transfer,
        readyForSubmission: Bool
    ) async throws -> PreparedFeePresentation {
        let resolved = try await resolveTransfer(
            for: transfer,
            failure: TransferServiceError.cannotEstimateFee(reason:)
        )

        do {
            let estimateRequest = resolved.request
            let identity = try TonTransferIntentIdentity(request: estimateRequest)
            let generation = feeQuoteStore.begin(identity: identity)
            do {
                let quote = try await sendService.quote(estimateRequest)
                try Task.checkCancellation()
                guard feeQuoteStore.commit(
                    quote,
                    identity: identity,
                    generation: generation,
                    readyForSubmission: readyForSubmission
                ) else {
                    throw CancellationError()
                }
                // Close cancellation between the remote result and local publication. `fail`
                // below synchronously revokes this exact generation if cancellation won.
                try Task.checkCancellation()
                return PreparedFeePresentation(
                    fee: BigUInt(quote.requiredTonNanotons),
                    presentationID: quote.quoteIDHex
                )
            } catch {
                feeQuoteStore.fail(generation: generation)
                throw error
            }
        } catch let error as TransferServiceError {
            throw error
        } catch {
            throw TransferServiceError.cannotEstimateFee(reason: "TON transfer validation or emulation failed")
        }
    }

    func submit(transfer: Transfer) async throws -> String {
        #if !DEBUG
            guard wallet.legacyTonAccount != nil else { throw TransferServiceError.tonProductionSendDisabled }
        #endif
        let resolved = try await resolveTransfer(
            for: transfer,
            failure: TransferServiceError.transferFailed(reason:)
        )

        let identity = try TonTransferIntentIdentity(
            request: resolved.request
        )
        // Atomically consume the exact quote. A nil quote is still passed through so
        // TonSendService can recover an already-persisted same-intent BOC after restart;
        // a genuinely fresh unquoted send fails before signing or remote work.
        let feeQuote = feeQuoteStore.consume(identity: identity)

        do {
            return try await sendService.send(
                resolved.request,
                feeQuote: feeQuote,
                legacyAccount: wallet.legacyTonAccount,
                signingCredentials: {
                    try self.mnemonicProvider.tonSigningCredentials(for: self.wallet, chain: self.chain)
                }
            ).messageHashHex
        } catch let error as TonSendServiceError {
            if case let .priorIntentConfirmed(identity, messageHashHex) = error {
                throw TransferServiceError.tonPriorTransferConfirmed(
                    identity: identity,
                    messageHashHex: messageHashHex
                )
            }
            if case let .broadcastOutcomeUnknown(messageHashHex) = error {
                throw TransferServiceError.tonBroadcastOutcomeUnknown(
                    messageHashHex: messageHashHex
                )
            }
            throw TransferServiceError.transferFailed(reason: "TON transfer validation, emulation, or broadcast failed")
        } catch {
            throw TransferServiceError.transferFailed(reason: "TON transfer validation, emulation, or broadcast failed")
        }
    }

    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        feeTask?.cancel()
        feeTask = Task { [weak self, weak listener] in
            guard let self else {
                return
            }

            do {
                let presentation = try await self.prepareFee(
                    for: transfer,
                    readyForSubmission: false
                )
                guard !Task.isCancelled else {
                    return
                }
                if let listener = listener as? TonTransferFeePresentationListener {
                    listener.didReceiveTonFee(
                        fee: presentation.fee,
                        presentationID: presentation.presentationID
                    )
                } else {
                    listener?.didReceiveFee(fee: presentation.fee)
                }
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                listener?.didReceiveFeeError(feeError: error)
            }
        }
    }

    func unsubscribe() {
        feeQuoteStore.invalidate()
        feeTask?.cancel()
        feeTask = nil
    }

    func confirmFeePresentation(id: String, fee: BigUInt) async -> Bool {
        feeQuoteStore.activate(presentationID: id, fee: fee)
    }

    func acknowledgeSubmittedTransfer(hash: String, transfer: Transfer) async -> Bool {
        guard let resolved = try? await resolveTransfer(
            for: transfer,
            failure: TransferServiceError.transferFailed(reason:)
        ) else {
            return false
        }
        guard let identity = try? TonTransferIntentIdentity(
            request: resolved.request
        ) else {
            return false
        }
        return await acknowledgeConfirmedTransfer(
            hash: hash,
            senderAddress: resolved.senderAddress,
            identity: identity
        )
    }

    func acknowledgeRecoveredTransfer(
        hash: String,
        identity: TonTransferIntentIdentity
    ) async -> Bool {
        guard let senderAddress = UniversalWalletAccountAddressResolver.address(
            for: chain,
            wallet: wallet
        ),
            let sender = try? TonSwift.Address.parse(senderAddress),
            sender.toRaw() == identity.sender
        else {
            return false
        }
        return await acknowledgeConfirmedTransfer(
            hash: hash,
            senderAddress: senderAddress,
            identity: identity
        )
    }

    private func acknowledgeConfirmedTransfer(
        hash: String,
        senderAddress: String,
        identity: TonTransferIntentIdentity
    ) async -> Bool {
        do {
            try await sendService.acknowledgeConfirmedTransfer(
                senderAddress: senderAddress,
                identity: identity,
                messageHashHex: hash
            )
            return true
        } catch {
            return false
        }
    }

    static func supportsAsset(_ chainAsset: ChainAsset, allowLegacyJettons: Bool) -> Bool {
        let asset = chainAsset.asset
        if chainAsset.isNative, asset.isNative, asset.isUtility,
           asset.id == UniversalWalletRegistry.tonNativeAssetId || asset.id.uppercased() == "TON",
           asset.symbol.uppercased() == "TON", asset.precision == 9,
           asset.type == nil || asset.type == .normal { return true }
        return allowLegacyJettons && !chainAsset.isNative && !asset.isNative && !asset.isUtility &&
            asset.type != .normal && asset.ethereumType == nil && asset.precision <= 255 &&
            (try? TonTransferTransactionBuilder.canonicalMainnetAddress(asset.id, basechainOnly: true)) != nil
    }

    private func resolveTransfer(
        for transfer: Transfer,
        failure: (String) -> TransferServiceError
    ) async throws -> ResolvedTransfer {
        guard transfer.tip == nil, transfer.appId == nil else {
            throw failure("TON tips and app identifiers are not supported")
        }

        guard transfer.chainAsset.chain.chainId == chain.chainId else {
            throw failure("TON transfer chain does not match the selected service")
        }

        let chainId = chain.chainId.lowercased()
        guard !(chain.options ?? []).contains(.testnet),
              chainId == TonChainSelection.mainnetChainId ||
              chainId == UniversalWalletRegistry.tonMainnetRegistryEntry.chainId ||
              chainId == UniversalWalletRegistry.tonMainnetRegistryEntry.id
        else {
            throw failure("Unsupported TON network: \(chain.chainId)")
        }

        let asset = transfer.chainAsset.asset
        guard Self.supportsAsset(transfer.chainAsset, allowLegacyJettons: wallet.legacyTonAccount != nil) else {
            throw failure("Unsupported TON asset")
        }

        guard let sourceAddress = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) else {
            throw failure("TON account address is unavailable for \(chain.chainId)")
        }
        guard let account = wallet.fetch(for: chain.accountRequest()),
              account.publicKey.count == 32
        else {
            throw failure("TON public key is unavailable for \(chain.chainId)")
        }

        if !transfer.chainAsset.isNative {
            let recipient = try TonTransferTransactionBuilder.canonicalMainnetAddress(transfer.receiver)
            let tokenWallet = try await sendService.resolveJettonWallet(
                ownerAddress: sourceAddress,
                assetAddress: asset.id,
                recipientAddress: recipient,
                amount: transfer.amount.description,
                precision: Int(asset.precision)
            )
            let details = try TonJettonTransferDetails(
                masterAddress: tokenWallet.masterAddress,
                recipientAddress: recipient,
                amount: transfer.amount.description
            )
            return ResolvedTransfer(
                publicKey: account.publicKey,
                senderAddress: sourceAddress,
                recipientAddress: tokenWallet.walletAddress,
                amountNanotons: TonJettonTransferDetails.attachedNanotons,
                bounce: true,
                jetton: details
            )
        }

        let bounce: Bool
        do {
            bounce = try TonTransferTransactionBuilder.requiredBounceFlag(
                forRecipientAddress: transfer.receiver
            )
        } catch {
            throw failure("TON recipient address or bounce policy is invalid")
        }

        return ResolvedTransfer(
            publicKey: account.publicKey,
            senderAddress: sourceAddress,
            recipientAddress: transfer.receiver,
            amountNanotons: transfer.amount.description,
            bounce: bounce,
            jetton: nil
        )
    }
}
