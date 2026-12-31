import CryptoKit
import Foundation
import TonSwift

enum TonTransferFeeQuoteError: Error, Equatable {
    case invalidVersion
    case invalidEndpoint
    case invalidTiming
    case invalidBinding
    case invalidFee
}

/// A short-lived, immutable confirmation quote for one exact native TON transfer template.
///
/// The quote binds the user-visible fee to the canonical unsigned Wallet V4R2 signing
/// payload. A signed submission must reproduce that payload byte-for-byte and signed
/// emulation must cost no more than the quoted fee, but for the storage rent that the
/// account owes for the time in between, before the app may broadcast.
struct TonTransferFeeQuote: Equatable, Sendable {
    static let currentVersion: UInt8 = 1
    static let maximumAgeSeconds: UInt64 = 30
    static let transportContract = "tonapi-swift-0.1.7"
    /// A Wallet V4R2 account owes rent for every second since its last transaction, and pays it with the next one. It
    /// was 1 nanoton each 16 seconds on 31 December 2026, so the signed message always costs a little more than its
    /// quote. One hundredth of the confirmed fee is more than an hour of it; a signed message lives for five minutes.
    static let maximumFeeIncreaseDivisor: UInt64 = 100

    let version: UInt8
    let quoteIDHex: String
    let templateCreatedAt: UInt64
    let issuedAt: UInt64
    let expiresAt: UInt64
    let endpointOrigin: String
    let publicKey: Data
    let identity: TonTransferIntentIdentity
    let intent: TonEmulationIntent
    let transactionRequest: TonTransferTransactionRequest
    let walletState: TonWalletRemoteState
    let unsignedMessage: TonUnsignedEmulationMessage
    let feeNanotons: UInt64
    let executionEffects: TonConnectExecutionEffects?

    var effectDescriptions: [String] { executionEffects?.descriptions ?? [] }

    /// Maximum TON required upfront. Jetton contracts return what is left of the attached TON to the
    /// original owner; confirmation still reserves all of it.
    var requiredTonNanotons: UInt64 {
        feeNanotons + (identity.tonConnect != nil || identity.jetton != nil ? UInt64(identity.amountNanotons)! : 0)
    }

    /// Whether the fee of the signed message is the one the user confirmed. It may be lower: a payment that arrived in
    /// between has paid the rent.
    func covers(signedFeeNanotons: UInt64?) -> Bool {
        guard let signedFeeNanotons, signedFeeNanotons > 0 else { return false }
        return signedFeeNanotons <= feeNanotons ||
            signedFeeNanotons - feeNanotons <= feeNanotons / Self.maximumFeeIncreaseDivisor
    }

    init(
        version: UInt8 = TonTransferFeeQuote.currentVersion,
        expectedQuoteIDHex: String? = nil,
        templateCreatedAt: UInt64,
        issuedAt: UInt64,
        expiresAt: UInt64,
        endpointOrigin: String,
        publicKey: Data,
        identity: TonTransferIntentIdentity,
        intent: TonEmulationIntent,
        transactionRequest: TonTransferTransactionRequest,
        walletState: TonWalletRemoteState,
        unsignedMessage: TonUnsignedEmulationMessage,
        feeNanotons: UInt64,
        executionEffects: TonConnectExecutionEffects? = nil
    ) throws {
        guard version == Self.currentVersion else {
            throw TonTransferFeeQuoteError.invalidVersion
        }
        guard let endpointURL = URL(string: endpointOrigin),
              endpointURL.absoluteString == endpointOrigin,
              TonAPIClientFactory.reviewedSendNetwork(for: endpointURL) == identity.network
        else {
            throw TonTransferFeeQuoteError.invalidEndpoint
        }
        guard templateCreatedAt <= issuedAt,
              issuedAt < expiresAt,
              expiresAt - issuedAt <= Self.maximumAgeSeconds,
              expiresAt < transactionRequest.validUntil,
              transactionRequest.validUntil - expiresAt >= TonTransferTransactionBuilder.minimumLifetimeSeconds,
              transactionRequest.validUntil - templateCreatedAt >= TonTransferTransactionBuilder.minimumLifetimeSeconds,
              identity.tonConnect != nil || transactionRequest.validUntil - templateCreatedAt <= TonTransferTransactionBuilder.maximumLifetimeSeconds,
              transactionRequest.validUntil <= UInt64(UInt32.max)
        else {
            throw TonTransferFeeQuoteError.invalidTiming
        }
        guard feeNanotons > 0,
              feeNanotons <= TonSendService.defaultMaximumFeeNanotons
        else {
            throw TonTransferFeeQuoteError.invalidFee
        }
        guard publicKey.count == 32,
              publicKey.contains(where: { $0 != 0 }),
              unsignedMessage.publicKey == publicKey,
              unsignedMessage.bocBase64 == unsignedMessage.boc.base64EncodedString(),
              !unsignedMessage.boc.isEmpty,
              unsignedMessage.boc.count <= (identity.tonConnect == nil ? TonTransferTransactionBuilder.maximumBocBytes : TonTransferTransactionBuilder.maximumTonConnectBocBytes),
              transactionRequest.asset == identity.asset,
              transactionRequest.tonConnect == identity.tonConnect,
              intent.tonConnect == identity.tonConnect,
              (identity.tonConnect != nil) == (executionEffects != nil),
              transactionRequest.jetton == identity.jetton,
              intent.jetton == identity.jetton,
              transactionRequest.network == identity.network,
              transactionRequest.senderAddress == identity.sender,
              transactionRequest.recipientAddress == identity.recipient,
              transactionRequest.amountNanotons == identity.amountNanotons,
              transactionRequest.bounce == identity.bounce,
              transactionRequest.comment == identity.comment,
              intent.senderAddress == identity.sender,
              intent.recipientAddress == identity.recipient,
              intent.amountNanotons.description == identity.amountNanotons,
              intent.bounce == identity.bounce,
              intent.messageBodyHashHex == (try identity.tonConnect.map { try $0.bindingHashHex() } ??
                  TonTransferTransactionBuilder.messageBodyHashHex(
                      comment: identity.comment,
                      jetton: identity.jetton,
                      senderAddress: identity.sender
                  )),
              transactionRequest.sequenceNumber == walletState.sequenceNumber,
              transactionRequest.includeStateInit == !walletState.isInitialized,
              (try? TonSwift.Address.parse(unsignedMessage.walletAddress).toRaw()) == identity.sender,
              unsignedMessage.sequenceNumber == walletState.sequenceNumber,
              unsignedMessage.validUntil == transactionRequest.validUntil,
              unsignedMessage.includesStateInit == !walletState.isInitialized,
              Self.isLowercaseHash(unsignedMessage.messageHashHex),
              Self.isLowercaseHash(unsignedMessage.signingPayloadHashHex)
        else {
            throw TonTransferFeeQuoteError.invalidBinding
        }

        let computedQuoteID = try TonTransferFeeQuoteBinding.quoteIDHex(.init(
            version: version,
            templateCreatedAt: templateCreatedAt,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            endpointOrigin: endpointOrigin,
            publicKey: publicKey,
            identity: identity,
            intent: intent,
            transactionRequest: transactionRequest,
            walletState: walletState,
            unsignedMessage: unsignedMessage,
            feeNanotons: feeNanotons,
            executionEffects: executionEffects
        ))
        if let expectedQuoteIDHex,
           expectedQuoteIDHex != computedQuoteID {
            throw TonTransferFeeQuoteError.invalidBinding
        }

        self.version = version
        quoteIDHex = computedQuoteID
        self.templateCreatedAt = templateCreatedAt
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.endpointOrigin = endpointOrigin
        self.publicKey = publicKey
        self.identity = identity
        self.intent = intent
        self.transactionRequest = transactionRequest
        self.walletState = walletState
        self.unsignedMessage = unsignedMessage
        self.feeNanotons = feeNanotons
        self.executionEffects = executionEffects
    }

    func validate(at now: UInt64, endpointOrigin currentEndpointOrigin: String?) throws {
        guard currentEndpointOrigin == endpointOrigin else {
            throw TonTransferFeeQuoteError.invalidEndpoint
        }
        guard now >= issuedAt,
              now <= expiresAt,
              now < transactionRequest.validUntil,
              transactionRequest.validUntil - now >= TonTransferTransactionBuilder.minimumLifetimeSeconds
        else {
            throw TonTransferFeeQuoteError.invalidTiming
        }
        _ = try TonTransferFeeQuote(
            version: version,
            expectedQuoteIDHex: quoteIDHex,
            templateCreatedAt: templateCreatedAt,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            endpointOrigin: endpointOrigin,
            publicKey: publicKey,
            identity: identity,
            intent: intent,
            transactionRequest: transactionRequest,
            walletState: walletState,
            unsignedMessage: unsignedMessage,
            feeNanotons: feeNanotons,
            executionEffects: executionEffects
        )
    }

    private static func isLowercaseHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { byte in
            (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
        }
    }
}

private enum TonTransferFeeQuoteBinding {
    struct Binding {
        let version: UInt8
        let templateCreatedAt: UInt64
        let issuedAt: UInt64
        let expiresAt: UInt64
        let endpointOrigin: String
        let publicKey: Data
        let identity: TonTransferIntentIdentity
        let intent: TonEmulationIntent
        let transactionRequest: TonTransferTransactionRequest
        let walletState: TonWalletRemoteState
        let unsignedMessage: TonUnsignedEmulationMessage
        let feeNanotons: UInt64
        let executionEffects: TonConnectExecutionEffects?
    }

    private static let domain = Data("fearless.ton.fee-quote.v1\0".utf8)

    static func quoteIDHex(_ context: Binding) throws -> String {
        let version = context.version
        let templateCreatedAt = context.templateCreatedAt
        let issuedAt = context.issuedAt
        let expiresAt = context.expiresAt
        let endpointOrigin = context.endpointOrigin
        let publicKey = context.publicKey
        let identity = context.identity
        let intent = context.intent
        let transactionRequest = context.transactionRequest
        let walletState = context.walletState
        let unsignedMessage = context.unsignedMessage
        let feeNanotons = context.feeNanotons
        let executionEffects = context.executionEffects

        var payload = domain
        payload.append(version)
        append(Self.transportContractData, to: &payload)
        append(endpointOrigin, to: &payload)
        append(publicKey, to: &payload)
        if let connect = identity.tonConnect {
            append("ton-connect", to: &payload)
            append(try connect.canonicalData(), to: &payload)
            append(executionEffects?.actionsData ?? Data(), to: &payload)
        } else if let jetton = identity.jetton {
            append("jetton", to: &payload)
            append(jetton.masterAddress, to: &payload)
            append(jetton.recipientAddress, to: &payload)
            append(jetton.amount, to: &payload)
        } else {
            append("native-ton", to: &payload)
        }
        append(identity.network.rawValue, to: &payload)
        append(identity.sender, to: &payload)
        append(identity.recipient, to: &payload)
        append(identity.amountNanotons, to: &payload)
        payload.append(identity.bounce ? 1 : 0)
        if let comment = identity.comment {
            payload.append(1)
            append(comment, to: &payload)
        } else {
            payload.append(0)
        }
        append(intent.messageBodyHashHex, to: &payload)
        append(templateCreatedAt, to: &payload)
        append(issuedAt, to: &payload)
        append(expiresAt, to: &payload)
        append(transactionRequest.sequenceNumber, to: &payload)
        payload.append(walletState.isInitialized ? 1 : 0)
        payload.append(unsignedMessage.includesStateInit ? 1 : 0)
        append(transactionRequest.validUntil, to: &payload)
        append(unsignedMessage.messageHashHex, to: &payload)
        append(unsignedMessage.signingPayloadHashHex, to: &payload)
        append(Data(SHA256.hash(data: unsignedMessage.boc)), to: &payload)
        append(feeNanotons, to: &payload)
        return Data(SHA256.hash(data: payload)).map { String(format: "%02x", $0) }.joined()
    }

    private static var transportContractData: Data {
        Data(TonTransferFeeQuote.transportContract.utf8)
    }

    private static func append(_ value: String, to data: inout Data) {
        append(Data(value.utf8), to: &data)
    }

    private static func append(_ value: Data, to data: inout Data) {
        precondition(value.count <= Int(UInt32.max))
        append(UInt32(value.count), to: &data)
        data.append(value)
    }

    private static func append(_ value: UInt64, to data: inout Data) {
        data.append(contentsOf: (0 ..< 8).map { offset in
            UInt8(truncatingIfNeeded: value >> UInt64((7 - offset) * 8))
        })
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        data.append(contentsOf: (0 ..< 4).map { offset in
            UInt8(truncatingIfNeeded: value >> UInt32((3 - offset) * 8))
        })
    }
}
