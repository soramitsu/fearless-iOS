import Foundation
import BigInt
import TonAPI
import TonSwift

protocol TonTransferRemoteProtocol: Sendable {
    var reviewedSignedOperationOrigin: String? { get }
    func jettonWallet(ownerAddress: String, assetAddress: String, amount: String, precision: Int) async throws
        -> TonResolvedJettonWallet
    func walletState(address: String) async throws -> TonWalletRemoteState
    func recipientRequiresMemo(address: String) async throws -> Bool
    func emulateUnsigned(
        message: TonUnsignedEmulationMessage,
        intent: TonEmulationIntent
    ) async throws -> TonEmulationResult
    func emulateSigned(
        message: TonSignedExternalMessage,
        intent: TonEmulationIntent
    ) async throws -> TonEmulationResult
    func broadcast(message: TonSignedExternalMessage) async throws
    func reconcile(
        message: TonSignedExternalMessage,
        intent: TonEmulationIntent
    ) async throws -> TonReconciliationResult
    /// The sender's sequence number as a block made after `time` holds it, by the chain's own clock. Nil while the
    /// newest block is older than that.
    func sequenceNumber(
        ofSenderOf message: TonSignedExternalMessage,
        inBlockAfter time: UInt64
    ) async throws -> UInt64?
}

extension TonTransferRemoteProtocol {
    var reviewedSignedOperationOrigin: String? { nil }
    func jettonWallet(
        ownerAddress _: String,
        assetAddress _: String,
        amount _: String,
        precision _: Int
    ) async throws -> TonResolvedJettonWallet {
        throw TonTransferTransactionBuilderError.unsupportedAsset
    }

    func sequenceNumber(
        ofSenderOf _: TonSignedExternalMessage,
        inBlockAfter _: UInt64
    ) async throws -> UInt64? {
        nil
    }
}

struct TonResolvedJettonWallet: Equatable, Sendable {
    let masterAddress: String
    let walletAddress: String
}

enum TonReconciliationResult: Equatable, Sendable {
    case confirmed
    case notFound
}

struct TonEmulationIntent: Equatable, Sendable {
    let network: TonTransferNetwork
    let senderAddress: String
    let recipientAddress: String
    let amountNanotons: Int64
    let bounce: Bool
    let messageBodyHashHex: String
    let jetton: TonJettonTransferDetails?
    let tonConnect: TonConnectTransferRequest?

    init(request: TonNativeTransferDetails) throws {
        let identity = try TonTransferIntentIdentity(request: request)
        guard let amount = Int64(identity.amountNanotons),
              amount > 0 || identity.tonConnect != nil
        else {
            throw TonTransferTransactionBuilderError.invalidAmount
        }
        network = identity.network
        senderAddress = identity.sender
        recipientAddress = identity.recipient
        amountNanotons = amount
        bounce = identity.bounce
        messageBodyHashHex = try identity.tonConnect.map { try $0.bindingHashHex() } ?? TonTransferTransactionBuilder
            .messageBodyHashHex(
                comment: identity.comment, jetton: identity.jetton, senderAddress: identity.sender
            )
        jetton = identity.jetton
        tonConnect = identity.tonConnect
    }
}

struct TonWalletRemoteState: Equatable, Sendable {
    let sequenceNumber: UInt64
    let isInitialized: Bool
}

struct TonEmulationResult: Equatable, Sendable {
    let accepted: Bool
    let totalFeeNanotons: UInt64?
    var executionEffects: TonConnectExecutionEffects?
}

struct TonNativeSendRequest: Equatable, Sendable {
    let asset: TonTransferAsset
    let network: TonTransferNetwork
    let mnemonic: String
    let legacyNativePrivateKey: Data?
    let passphrase: String
    let derivationPath: String
    let senderAddress: String
    let recipientAddress: String
    let amountNanotons: String
    let bounce: Bool
    let comment: String?
    let jetton: TonJettonTransferDetails?
    let tonConnect: TonConnectTransferRequest?

    init(
        asset: TonTransferAsset = .nativeTon,
        network: TonTransferNetwork = .mainnet,
        mnemonic: String,
        passphrase: String = "",
        derivationPath: String = UniversalWalletDerivationPaths.tonDefault,
        senderAddress: String,
        recipientAddress: String,
        amountNanotons: String,
        bounce: Bool,
        comment: String? = nil,
        legacyNativePrivateKey: Data? = nil,
        jetton: TonJettonTransferDetails? = nil,
        tonConnect: TonConnectTransferRequest? = nil
    ) {
        self.asset = asset
        self.network = network
        self.mnemonic = mnemonic
        self.legacyNativePrivateKey = legacyNativePrivateKey
        self.passphrase = passphrase
        self.derivationPath = derivationPath
        self.senderAddress = senderAddress
        self.recipientAddress = recipientAddress
        self.amountNanotons = amountNanotons
        self.bounce = bounce
        self.comment = comment
        self.jetton = jetton
        self.tonConnect = tonConnect
    }
}

struct TonSigningCredentials: Equatable, Sendable {
    let mnemonic: String
    let legacyNativePrivateKey: Data?
    let passphrase: String
    let derivationPath: String

    init(
        mnemonic: String,
        passphrase: String = "",
        derivationPath: String = UniversalWalletDerivationPaths.tonDefault,
        legacyNativePrivateKey: Data? = nil
    ) {
        self.mnemonic = mnemonic
        self.legacyNativePrivateKey = legacyNativePrivateKey
        self.passphrase = passphrase
        self.derivationPath = derivationPath
    }
}

struct TonNativeEstimateRequest: Equatable, Sendable {
    let asset: TonTransferAsset
    let network: TonTransferNetwork
    let publicKey: Data
    let senderAddress: String
    let recipientAddress: String
    let amountNanotons: String
    let bounce: Bool
    let comment: String?
    let jetton: TonJettonTransferDetails?
    let tonConnect: TonConnectTransferRequest?

    init(
        asset: TonTransferAsset = .nativeTon,
        network: TonTransferNetwork = .mainnet,
        publicKey: Data,
        senderAddress: String,
        recipientAddress: String,
        amountNanotons: String,
        bounce: Bool,
        comment: String? = nil,
        jetton: TonJettonTransferDetails? = nil,
        tonConnect: TonConnectTransferRequest? = nil
    ) {
        self.asset = asset
        self.network = network
        self.publicKey = publicKey
        self.senderAddress = senderAddress
        self.recipientAddress = recipientAddress
        self.amountNanotons = amountNanotons
        self.bounce = bounce
        self.comment = comment
        self.jetton = jetton
        self.tonConnect = tonConnect
    }
}

protocol TonNativeTransferDetails {
    var asset: TonTransferAsset { get }
    var network: TonTransferNetwork { get }
    var senderAddress: String { get }
    var recipientAddress: String { get }
    var amountNanotons: String { get }
    var bounce: Bool { get }
    var comment: String? { get }
    var jetton: TonJettonTransferDetails? { get }
    var tonConnect: TonConnectTransferRequest? { get }
}

extension TonNativeTransferDetails { var tonConnect: TonConnectTransferRequest? { nil } }
extension TonNativeSendRequest: TonNativeTransferDetails {}
extension TonNativeEstimateRequest: TonNativeTransferDetails {}

struct TonPreparedTransferTransaction: Equatable, Sendable {
    let signedMessage: TonSignedExternalMessage
    let walletState: TonWalletRemoteState
    let emulation: TonEmulationResult
}

struct TonEstimatedTransferTransaction: Equatable, Sendable {
    let emulationMessage: TonUnsignedEmulationMessage
    let walletState: TonWalletRemoteState
    let emulation: TonEmulationResult
    let templateCreatedAt: UInt64
}

struct TonSentTransferTransaction: Equatable, Sendable {
    let prepared: TonPreparedTransferTransaction
    let messageHashHex: String
}

enum TonSendServiceError: Error, Equatable {
    case productionSendDisabled
    case invalidAccount
    case invalidClock
    case inconsistentWalletState
    case emulationRejected
    case invalidEmulationFee
    case recipientMemoRequired
    case walletStateTimedOut
    case recipientInspectionTimedOut
    case emulationTimedOut
    case broadcastTimedOut
    case reconciliationTimedOut
    case feeQuoteRequired
    case feeQuoteMismatch
    case feeQuoteExpired
    case untrustedFeeQuoteEndpoint
    case walletStateChangedSinceQuote
    case feeChangedAfterConfirmation(quoted: UInt64, signedEmulation: UInt64)
    case sendAlreadyInFlight(senderAddress: String)
    case differentPendingIntent(senderAddress: String)
    case priorIntentConfirmed(identity: TonTransferIntentIdentity, messageHashHex: String)
    /// Nobody can say whether an earlier message went through. This one was not sent.
    case priorIntentUnverified(identity: TonTransferIntentIdentity, messageHashHex: String)
    case broadcastOutcomeUnknown(messageHashHex: String)
}

/// What becomes of a recorded message whose outcome was unknown, before another one may be signed. A message that
/// was not found is never taken for one that did not land: the server can be behind, or the phone's clock ahead.
/// Only the chain can say that: see `provesNotSent`.
enum TonRecordedMessageSettlement: Equatable, Sendable {
    /// What the chain answered when it was asked for the message by its hash.
    enum LookUp: Equatable, Sendable {
        case landed
        /// It has a transaction, but not the reviewed one: the transfer failed, for example.
        case notAccepted
        case notFound
        case failed
    }

    /// It went through. The user is told before another message is signed.
    case landed
    /// It has held the account long enough, and nothing shows that it landed. The user is told once, and then the
    /// next one may go.
    case unverified
    /// It may land any moment, or the chain gave no usable answer. The record stays and nothing is sent.
    case unresolved

    /// How long after its signing a message holds the account at most. No message that this version signs lasts longer.
    /// Versions before 4.2.5 signed whatever expiry a website asked for, years if it liked.
    static let maximumHoldSeconds = TonTransferTransactionBuilder.maximumLifetimeSeconds
    /// How far the phone's clock may be ahead of the chain's, which is the one that ends a message's time.
    static let clockAllowanceSeconds: UInt64 = 60

    /// Whether the message signed at `signedAt` has held the account long enough. A clock that reads an earlier time
    /// than that was set back, and can't tell how much is left.
    static func holdIsOver(validUntil: UInt64, signedAt: UInt64, now: UInt64) -> Bool {
        guard now >= signedAt else {
            return true
        }
        return now - signedAt > maximumHoldSeconds + clockAllowanceSeconds ||
            (now > validUntil && now - validUntil > clockAllowanceSeconds)
    }

    /// The time that a block must be past before its state says that the message never landed. Every block after it is
    /// later still, and Wallet V4R2 refuses a message past its time, so the message can't land any more either.
    static func proofTime(validUntil: UInt64) -> UInt64 {
        validUntil + clockAllowanceSeconds
    }

    /// Whether the message was not sent, given the sequence number that a block past `proofTime` holds. A message that
    /// lands uses its number, whether its transfer succeeds or not, and nothing brings a number back.
    static func provesNotSent(recorded: UInt64, inBlockPastItsTime current: UInt64?) -> Bool {
        current == recorded
    }

    /// - Parameter current: The account's sequence number, read after the look-up; nil when that failed.
    static func decide(
        lookUp: LookUp,
        validUntil: UInt64,
        signedAt: UInt64,
        now: UInt64,
        recorded: UInt64,
        current: UInt64?
    ) -> TonRecordedMessageSettlement {
        switch lookUp {
        case .landed:
            return .landed
        case .failed:
            return .unresolved
        case .notAccepted, .notFound:
            break
        }
        guard let current else {
            return .unresolved
        }
        // A used sequence number lets the message land no more. The message itself may have used it.
        let slotIsUsed = current > recorded
        let isOver = slotIsUsed || holdIsOver(validUntil: validUntil, signedAt: signedAt, now: now)
        return isOver ? .unverified : .unresolved
    }
}

struct TonTransferIntentIdentity: Equatable, Hashable, Sendable {
    let sender: String
    let recipient: String
    let amountNanotons: String
    let bounce: Bool
    let comment: String?
    let jetton: TonJettonTransferDetails?
    let tonConnect: TonConnectTransferRequest?

    let network: TonTransferNetwork
    var coordinationKey: String { network == .testnet ? "testnet:" + sender : sender }
    var asset: TonTransferAsset {
        tonConnect != nil ? .tonConnect : (jetton.map { .jetton(masterAddress: $0.masterAddress) } ?? .nativeTon)
    }

    init(request: TonNativeTransferDetails) throws {
        try TonTransferTransactionBuilder.validateSupportedScope(
            asset: request.asset,
            network: request.network,
            jetton: request.jetton,
            tonConnect: request.tonConnect
        )
        guard request.amountNanotons.utf8.count <= 19 else {
            throw TonTransferTransactionBuilderError.invalidAmount
        }
        if let comment = request.comment,
           comment.utf8.count > TonTransferTransactionBuilder.maximumCommentBytes {
            throw TonTransferTransactionBuilderError.invalidComment
        }
        guard request.senderAddress.utf8.count <= TonTransferTransactionBuilder.maximumAddressInputBytes else {
            throw TonTransferTransactionBuilderError.invalidSenderAddress
        }
        do {
            sender = try TonSwift.Address.parse(request.senderAddress).toRaw()
        } catch {
            throw TonTransferTransactionBuilderError.invalidSenderAddress
        }
        guard request.recipientAddress.utf8.count <= TonTransferTransactionBuilder.maximumAddressInputBytes else {
            throw TonTransferTransactionBuilderError.invalidRecipientAddress
        }
        do {
            recipient = try TonSwift.Address.parse(request.recipientAddress).toRaw()
        } catch {
            throw TonTransferTransactionBuilderError.invalidRecipientAddress
        }
        amountNanotons = request.amountNanotons
        bounce = request.bounce
        comment = request.comment
        jetton = request.jetton
        tonConnect = request.tonConnect
        network = request.network
    }
}

struct TonPendingSignedIntent: Equatable, Sendable {
    let identity: TonTransferIntentIdentity
    let intent: TonEmulationIntent
    let message: TonSignedExternalMessage
    let walletState: TonWalletRemoteState
    let feeQuote: TonTransferFeeQuote?
    var emulation: TonEmulationResult?
    var confirmed: Bool = false
}

extension TonConnectTransferRequest {
    var estimateRequest: TonNativeEstimateRequest {
        TonNativeEstimateRequest(
            asset: .tonConnect,
            network: network,
            publicKey: publicKey,
            senderAddress: senderAddress,
            recipientAddress: messages[0].recipientAddress,
            amountNanotons: amountNanotons,
            bounce: messages[0].bounce,
            tonConnect: self
        )
    }
}

/// What a payment of the largest amount leaves in a TON wallet for the network. A wallet that is asked to send more than
/// it can pay for sends nothing and still pays the fee, so a quote for such an amount is refused.
enum TonSendReserve {
    /// About 25 times the usual fee, only to get a first quote.
    static let unquoted = Decimal(string: "0.01")!
    /// A larger amount takes more bytes, 533 nanotons for each, and the fee may grow by a hundredth.
    static let margin = Decimal(string: "0.00002")!

    static func amount(balance: Decimal, fee: Decimal?) -> Decimal {
        guard let fee else { return max(min(unquoted, balance / 2), 0) }
        return fee + margin
    }
}
