import BigInt
import CryptoKit
import Foundation
import TonSwift

enum TonTransferTransactionBuilderError: Error, Equatable {
    case unsupportedAsset
    case unsupportedNetwork
    case invalidPrivateKey
    case invalidPublicKey
    case invalidSenderAddress
    case invalidRecipientAddress
    case testnetAddressNotAllowed
    case unsupportedWorkchain
    case senderKeyMismatch
    case senderEqualsRecipient
    case ambiguousBounceFlag
    case bounceFlagMismatch
    case invalidAmount
    case invalidSequenceNumber
    case invalidStateInitPolicy
    case invalidExpiration
    case invalidComment
    case invalidSignature
    case serializationFailed
}

enum TonTransferAsset: Equatable, Hashable, Sendable {
    case nativeTon
    case jetton(masterAddress: String)
    case tonConnect
}

/// One standard TEP-74 transfer. There is no caller-controlled contract payload,
/// response address, attached TON amount, or forwarding amount.
struct TonJettonTransferDetails: Equatable, Hashable, Sendable {
    /// 0.064 TON for the token contracts, in nanotons, whatever the token's own decimals are. On 31 December 2026 they
    /// used 0.0005 to 0.022 TON of it; the rest comes back to the sender.
    static let attachedNanotons = "64000000"
    /// What versions up to 4.2.7 attached. A payment that they stored is still read, looked up and settled.
    static let formerAttachedNanotons = "640000000"
    let masterAddress: String
    let recipientAddress: String
    let amount: String

    init(masterAddress: String, recipientAddress: String, amount: String) throws {
        self.masterAddress = try TonTransferTransactionBuilder.canonicalMainnetAddress(
            masterAddress,
            basechainOnly: true
        )
        self.recipientAddress = try TonTransferTransactionBuilder.canonicalMainnetAddress(recipientAddress)
        _ = try TonTransferTransactionBuilder.parseAmount(amount)
        self.amount = amount
    }
}

enum TonTransferNetwork: String, Equatable, Hashable, Sendable, Codable {
    case mainnet
    case testnet
}

struct TonTransferTransactionRequest: Equatable, Sendable {
    let asset: TonTransferAsset
    let network: TonTransferNetwork
    let senderAddress: String
    let recipientAddress: String
    let amountNanotons: String
    let sequenceNumber: UInt64
    let includeStateInit: Bool?
    let validUntil: UInt64
    let bounce: Bool
    let comment: String?
    let jetton: TonJettonTransferDetails?
    let tonConnect: TonConnectTransferRequest?

    init(
        asset: TonTransferAsset = .nativeTon,
        network: TonTransferNetwork = .mainnet,
        senderAddress: String,
        recipientAddress: String,
        amountNanotons: String,
        sequenceNumber: UInt64,
        includeStateInit: Bool? = nil,
        validUntil: UInt64,
        bounce: Bool,
        comment: String?,
        jetton: TonJettonTransferDetails? = nil,
        tonConnect: TonConnectTransferRequest? = nil
    ) {
        self.asset = asset
        self.network = network
        self.senderAddress = senderAddress
        self.recipientAddress = recipientAddress
        self.amountNanotons = amountNanotons
        self.sequenceNumber = sequenceNumber
        self.includeStateInit = includeStateInit
        self.validUntil = validUntil
        self.bounce = bounce
        self.comment = comment
        self.jetton = jetton
        self.tonConnect = tonConnect
    }
}

struct TonSignedExternalMessage: Equatable, Sendable {
    let boc: Data
    let bocBase64: String
    let messageHashHex: String
    let signingPayloadHashHex: String
    let publicKey: Data
    let walletAddress: String
    let sequenceNumber: UInt64
    let validUntil: UInt64
    let includesStateInit: Bool
}

/// An external message bearing TonSwift's deliberately invalid empty-key signature. Keeping
/// this separate from `TonSignedExternalMessage` makes it impossible to pass fee previews to
/// the broadcast API by accident.
struct TonUnsignedEmulationMessage: Equatable, Sendable {
    let boc: Data
    let bocBase64: String
    let messageHashHex: String
    let signingPayloadHashHex: String
    let publicKey: Data
    let walletAddress: String
    let sequenceNumber: UInt64
    let validUntil: UInt64
    let includesStateInit: Bool
}

struct TonSignedMessageInspection: Equatable, Sendable {
    let messageHashHex: String
    let signingPayloadHashHex: String
    let signature: Data
    let walletID: UInt64
    let walletAddress: String
    let recipientAddress: String
    let amountNanotons: String
    let sequenceNumber: UInt64
    let validUntil: UInt64
    let includesStateInit: Bool
    let bounce: Bool
    let messageBodyHashHex: String
}

struct TonConnectTransferMessage: Equatable, Hashable, Sendable, Codable {
    let recipientAddress: String
    let amountNanotons: String
    let payloadBocBase64: String?
    let stateInitBocBase64: String?
    let payloadHashHex: String?
    let stateInitHashHex: String?
    let bounce: Bool
    let testOnly: Bool

    init(
        recipientAddress: String,
        amountNanotons: String,
        payloadBocBase64: String? = nil,
        stateInitBocBase64: String? = nil
    ) throws {
        let destination = try TonTransferTransactionBuilder.tonConnectAddress(recipientAddress)
        _ = try TonTransferTransactionBuilder.tonConnectAmount(amountNanotons)
        let payload = try payloadBocBase64.map { try TonTransferTransactionBuilder.tonConnectBoc($0) }
        let state = try stateInitBocBase64.map { try TonTransferTransactionBuilder.tonConnectBoc($0) }
        if let state {
            let slice = try state.cell.beginParse()
            _ = try StateInit.loadFrom(slice: slice)
            try slice.endParse()
            guard state.cell.hash() == (try TonSwift.Address.parse(raw: destination.raw)).hash else {
                throw TonTransferTransactionBuilderError.invalidRecipientAddress
            }
        }
        self.recipientAddress = destination.raw
        self.amountNanotons = amountNanotons
        self.payloadBocBase64 = payload?.base64
        self.stateInitBocBase64 = state?.base64
        payloadHashHex = payload?.hash
        stateInitHashHex = state?.hash
        bounce = destination.bounce
        testOnly = destination.testOnly
    }
}

struct TonConnectTransferRequest: Equatable, Hashable, Sendable, Codable {
    let publicKey: Data
    let senderAddress: String
    let network: TonTransferNetwork
    let validUntil: UInt64
    let replayIdentifier: String
    let messages: [TonConnectTransferMessage]
    let amountNanotons: String

    init(
        publicKey: Data,
        senderAddress: String,
        network: TonTransferNetwork,
        validUntil: UInt64,
        replayIdentifier: String,
        messages: [TonConnectTransferMessage]
    ) throws {
        guard (1 ... 4).contains(messages.count) else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        guard !replayIdentifier.isEmpty, replayIdentifier.utf8.count <= 512,
              !replayIdentifier.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            throw TonTransferTransactionBuilderError.unsupportedAsset
        }
        let sender = try TonTransferTransactionBuilder.tonConnectAddress(senderAddress)
        let rawSender = try TonSwift.Address.parse(raw: sender.raw)
        guard publicKey.count == 32, rawSender.workchain == 0,
              try WalletV4R2(publicKey: publicKey).address() == rawSender else {
            throw TonTransferTransactionBuilderError.senderKeyMismatch
        }
        if network == .mainnet, sender.testOnly || messages.contains(where: { $0.testOnly }) {
            throw TonTransferTransactionBuilderError.testnetAddressNotAllowed
        }
        guard validUntil > 0, validUntil <= UInt64(UInt32.max) else {
            throw TonTransferTransactionBuilderError.invalidExpiration
        }
        var total = BigUInt(0)
        var payloadBytes = 0
        for message in messages {
            total += try TonTransferTransactionBuilder.tonConnectAmount(message.amountNanotons)
            payloadBytes += message.payloadBocBase64?.utf8.count ?? 0
            payloadBytes += message.stateInitBocBase64?.utf8.count ?? 0
        }
        guard total <= BigUInt(Int64.max), payloadBytes <= 64 * 1024 else {
            throw TonTransferTransactionBuilderError.invalidAmount
        }
        self.publicKey = publicKey
        self.senderAddress = sender.raw
        self.network = network
        self.validUntil = validUntil
        self.replayIdentifier = replayIdentifier
        self.messages = messages
        amountNanotons = total.description
    }
}
