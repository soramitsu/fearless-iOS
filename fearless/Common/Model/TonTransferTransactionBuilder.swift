import BigInt
import CryptoKit
import Foundation
import TonSwift

private struct TonExternalMessageEnvelope {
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

/// Builds a signed TON Wallet V4R2 external message without performing network I/O.
///
/// Callers must obtain the sequence number and recipient account state from a reviewed
/// network endpoint. General mainnet routing remains gated on funded live evidence.
enum TonTransferTransactionBuilder {
    static let minimumLifetimeSeconds: UInt64 = 30
    static let maximumLifetimeSeconds: UInt64 = 300
    /// What one cell holds after the four bytes that say it is text.
    static let maximumCommentBytes = 123
    static let maximumAddressInputBytes = 128
    static let maximumAmountDigits = 37

    private static let privateKeyLength = 32
    private static let publicKeyLength = 32
    static let maximumBocBytes = 16 * 1024
    static let maximumTonConnectBocBytes = 64 * 1024
    private static let maximumCoins = (BigUInt(1) << 120) - 1
    private static let supportedRecipientWorkchains: Set<Int8> = [0, -1]

    static func buildAndSign(
        request: TonTransferTransactionRequest,
        privateKeySeed: Data,
        now: UInt64
    ) throws -> TonSignedExternalMessage {
        do {
            try validateSupportedScope(
                asset: request.asset,
                network: request.network,
                jetton: request.jetton,
                tonConnect: request.tonConnect
            )
            if let connect = request.tonConnect {
                guard request.validUntil <= tonConnectExpiration(requested: connect.validUntil, now: now) else {
                    throw TonTransferTransactionBuilderError.invalidExpiration
                }
            }
            let privateKey = try validatedPrivateKey(seed: privateKeySeed)
            let publicKey = privateKey.publicKey.rawRepresentation
            guard publicKey.count == publicKeyLength else {
                throw TonTransferTransactionBuilderError.invalidPrivateKey
            }

            let secretKey = privateKeySeed + publicKey
            guard secretKey.count == privateKeyLength + publicKeyLength else {
                throw TonTransferTransactionBuilderError.invalidPrivateKey
            }
            let message = try build(
                request: request,
                publicKey: publicKey,
                signer: WalletTransferSecretKeySigner(secretKey: secretKey),
                now: now
            )
            return TonSignedExternalMessage(
                boc: message.boc,
                bocBase64: message.bocBase64,
                messageHashHex: message.messageHashHex,
                signingPayloadHashHex: message.signingPayloadHashHex,
                publicKey: message.publicKey,
                walletAddress: message.walletAddress,
                sequenceNumber: message.sequenceNumber,
                validUntil: message.validUntil,
                includesStateInit: message.includesStateInit
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
    }

    /// Builds the same transfer envelope with a deliberately invalid 64-byte signature.
    /// This payload is only valid with TonAPI's explicit `ignore_signature_check` emulation
    /// option and cannot authorize a blockchain transaction.
    static func buildForFeeEstimation(
        request: TonTransferTransactionRequest,
        publicKey: Data,
        now: UInt64
    ) throws -> TonUnsignedEmulationMessage {
        do {
            try validateSupportedScope(
                asset: request.asset,
                network: request.network,
                jetton: request.jetton,
                tonConnect: request.tonConnect
            )
            try validatePublicKey(publicKey)
            let message = try build(
                request: request,
                publicKey: publicKey,
                signer: WalletTransferEmptyKeySigner(),
                now: now
            )
            return TonUnsignedEmulationMessage(
                boc: message.boc,
                bocBase64: message.bocBase64,
                messageHashHex: message.messageHashHex,
                signingPayloadHashHex: message.signingPayloadHashHex,
                publicKey: message.publicKey,
                walletAddress: message.walletAddress,
                sequenceNumber: message.sequenceNumber,
                validUntil: message.validUntil,
                includesStateInit: message.includesStateInit
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
    }

    /// Rebuilds the canonical Wallet V4R2 envelope around an already-created signature.
    /// This is used only to validate a persisted bearer BOC byte-for-byte after restart.
    static func rebuildSignedMessage(
        request: TonTransferTransactionRequest,
        publicKey: Data,
        signature: Data,
        now: UInt64
    ) throws -> TonSignedExternalMessage {
        guard signature.count == 64 else {
            throw TonTransferTransactionBuilderError.invalidSignature
        }
        do {
            try validateSupportedScope(
                asset: request.asset,
                network: request.network,
                jetton: request.jetton,
                tonConnect: request.tonConnect
            )
            try validatePublicKey(publicKey)
            let message = try build(
                request: request,
                publicKey: publicKey,
                signer: TonFixedSignatureSigner(signature: signature),
                now: now
            )
            return TonSignedExternalMessage(
                boc: message.boc,
                bocBase64: message.bocBase64,
                messageHashHex: message.messageHashHex,
                signingPayloadHashHex: message.signingPayloadHashHex,
                publicKey: message.publicKey,
                walletAddress: message.walletAddress,
                sequenceNumber: message.sequenceNumber,
                validUntil: message.validUntil,
                includesStateInit: message.includesStateInit
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
    }

    /// Strictly inspects the exact single-root signed BOC. Callers independently compare
    /// this result with the journal record and a byte-for-byte canonical rebuild.
    static func inspectSignedMessage(
        _ boc: Data,
        tonConnect: TonConnectTransferRequest? = nil
    ) throws -> TonSignedMessageInspection {
        let root = try parseBoundedBoc(
            boc,
            maximumBytes: tonConnect == nil ? maximumBocBytes : maximumTonConnectBocBytes
        )
        let rootSlice = try root.beginParse()
        let externalMessage = try Message.loadFrom(slice: rootSlice)

        guard case let .externalInInfo(externalInfo) = externalMessage.info,
              externalInfo.src == nil,
              externalInfo.importFee.rawValue == 0
        else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }

        let bodySlice = try externalMessage.body.beginParse()
        guard bodySlice.remainingBits >= 512 else {
            throw TonTransferTransactionBuilderError.invalidSignature
        }
        let signature = try bodySlice.loadBytes(64)
        let signingCell = try bodySlice.clone().toCell()
        let walletID = try bodySlice.loadUint(bits: 32)
        let validUntil = try bodySlice.loadUint(bits: 32)
        let sequenceNumber = try bodySlice.loadUint(bits: 32)
        let operation = try bodySlice.loadUint(bits: 8)
        guard operation == 0, (1 ... 4).contains(bodySlice.remainingRefs),
              bodySlice.remainingRefs == (tonConnect?.messages.count ?? 1) else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        var inspected: [(info: CommonMsgInfoRelaxedInternal, body: Cell)] = []
        var total = BigUInt(0)
        for index in 0 ..< (tonConnect?.messages.count ?? 1) {
            let sendMode = try bodySlice.loadUint(bits: 8)
            guard sendMode == UInt64(SendMode.walletDefault().rawValue)
            else { throw TonTransferTransactionBuilderError.serializationFailed }
            let internalMessage = try MessageRelaxed.loadFrom(slice: bodySlice.loadRef().beginParse())
            guard case let .internalInfo(info) = internalMessage.info,
                  info.ihrDisabled, !info.bounced, try info.src.asInternal() == nil,
                  info.value.other.isEmpty, info.ihrFee.rawValue == 0, info.forwardFee.rawValue == 0,
                  info.createdLt == 0,
                  info.createdAt == 0 else { throw TonTransferTransactionBuilderError.serializationFailed }
            if let expected = tonConnect?.messages[index] {
                let stateHash = try internalMessage.stateInit
                    .map { try Builder().store($0).endCell().hash().tonHexString }
                let expectedBodyHash = try expected.payloadBocBase64
                    .map { try tonConnectBoc($0).hash } ?? messageBodyHashHex(comment: nil)
                guard info.dest.toRaw() == expected.recipientAddress,
                      info.value.coins.rawValue.description == expected.amountNanotons,
                      info.bounce == expected.bounce, stateHash == expected.stateInitHashHex,
                      internalMessage.body.hash().tonHexString == expectedBodyHash
                else { throw TonTransferTransactionBuilderError.serializationFailed }
            } else if internalMessage.stateInit != nil { throw TonTransferTransactionBuilderError.serializationFailed }
            inspected.append((info, internalMessage.body))
            total += info.value.coins.rawValue
        }
        try bodySlice.endParse()
        guard let first = inspected.first else { throw TonTransferTransactionBuilderError.serializationFailed }
        let internalInfo = first.info
        return TonSignedMessageInspection(
            messageHashHex: root.hash().tonHexString,
            signingPayloadHashHex: signingCell.hash().tonHexString,
            signature: signature,
            walletID: walletID,
            walletAddress: externalInfo.dest.toRaw(),
            recipientAddress: internalInfo.dest.toRaw(),
            amountNanotons: total.description,
            sequenceNumber: sequenceNumber,
            validUntil: validUntil,
            includesStateInit: externalMessage.stateInit != nil,
            bounce: internalInfo.bounce,
            messageBodyHashHex: try tonConnect.map { try $0.bindingHashHex() } ?? first.body.hash().tonHexString
        )
    }

    static func messageBodyHashHex(comment: String?) throws -> String {
        try validateComment(comment)
        return try messageBody(comment: comment).hash().tonHexString
    }

    static func canonicalMainnetAddress(_ value: String, basechainOnly: Bool = false) throws -> String {
        let parsed = try parseAddress(value, role: .recipient)
        try validateMainnetAddress(parsed, role: .recipient)
        guard (basechainOnly ? [Int8(0)] : [Int8(0), Int8(-1)]).contains(parsed.address.workchain) else {
            throw TonTransferTransactionBuilderError.unsupportedWorkchain
        }
        return parsed.address.toRaw()
    }

    static func messageBodyHashHex(
        comment: String?,
        jetton: TonJettonTransferDetails?,
        senderAddress: String
    ) throws -> String {
        try validateComment(comment)
        return try messageBody(comment: comment, jetton: jetton, senderAddress: senderAddress).hash().tonHexString
    }

    private static func messageBody(
        comment: String?,
        jetton: TonJettonTransferDetails?,
        senderAddress: String
    ) throws -> Cell {
        guard let jetton else { return try messageBody(comment: comment) }
        let recipient = try TonSwift.Address.parse(raw: jetton.recipientAddress)
        let sender = try TonSwift.Address.parse(raw: canonicalMainnetAddress(senderAddress, basechainOnly: true))
        guard recipient != sender else { throw TonTransferTransactionBuilderError.senderEqualsRecipient }
        guard let amount = Coins(rawValue: try parseAmount(jetton.amount)),
              let forward = Coins(rawValue: BigUInt(1)) else {
            throw TonTransferTransactionBuilderError.invalidAmount
        }
        let builder = try Builder()
            .store(uint: 0x0F8A_7EA5, bits: 32)
            .store(uint: 0, bits: 64)
            .store(amount)
            .store(recipient)
            .store(sender)
            .store(bit: false) // No custom payload.
            .store(forward)
        if let comment {
            // TEP-74 uses Either Cell ^Cell, not Maybe ^Cell after the discriminator.
            try builder.store(bit: true).store(ref: messageBody(comment: comment))
        } else {
            try builder.store(bit: false)
        }
        return try builder.endCell()
    }

    private static func build(
        request: TonTransferTransactionRequest,
        publicKey: Data,
        signer: WalletTransferSigner,
        now: UInt64
    ) throws -> TonExternalMessageEnvelope {
        if let tonConnect = request.tonConnect {
            return try buildTonConnect(tonConnect, transaction: request, publicKey: publicKey, signer: signer, now: now)
        }
        let sender = try parseAddress(request.senderAddress, role: .sender)
        let recipient = try parseAddress(request.recipientAddress, role: .recipient)
        if request.network == .mainnet {
            try validateMainnetAddress(sender, role: .sender)
            try validateMainnetAddress(recipient, role: .recipient)
        } else if sender.bounceable != nil && !sender.testOnly {
            throw TonTransferTransactionBuilderError.invalidSenderAddress
        }

        guard sender.address.workchain == 0 else {
            throw TonTransferTransactionBuilderError.unsupportedWorkchain
        }
        guard supportedRecipientWorkchains.contains(recipient.address.workchain) else {
            throw TonTransferTransactionBuilderError.unsupportedWorkchain
        }

        let wallet = WalletV4R2(workchain: 0, publicKey: publicKey)
        let walletAddress = try wallet.address()
        guard sender.address == walletAddress else {
            throw TonTransferTransactionBuilderError.senderKeyMismatch
        }
        guard recipient.address != walletAddress else {
            throw TonTransferTransactionBuilderError.senderEqualsRecipient
        }
        if let encodedBounce = recipient.bounceable, encodedBounce != request.bounce {
            throw TonTransferTransactionBuilderError.bounceFlagMismatch
        }

        if let jetton = request.jetton {
            guard [TonJettonTransferDetails.attachedNanotons, TonJettonTransferDetails.formerAttachedNanotons]
                .contains(request.amountNanotons),
                request.bounce, recipient.address.workchain == 0,
                recipient.address.toRaw() != jetton.masterAddress
            else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        }
        let amount = try parseAmount(request.amountNanotons)
        try validateSequenceNumber(request.sequenceNumber)
        let includesStateInit = request.includeStateInit ?? (request.sequenceNumber == 0)
        guard !includesStateInit || request.sequenceNumber == 0 else {
            throw TonTransferTransactionBuilderError.invalidStateInitPolicy
        }
        try validateExpiration(validUntil: request.validUntil, now: now)
        try validateComment(request.comment)

        let internalMessage = MessageRelaxed.internal(
            to: recipient.address,
            value: amount,
            bounce: request.bounce,
            body: try messageBody(
                comment: request.comment,
                jetton: request.jetton,
                senderAddress: request.senderAddress
            )
        )

        let transfer = try wallet.createTransfer(
            args: WalletTransferData(
                seqno: request.sequenceNumber,
                messages: [internalMessage],
                sendMode: .walletDefault(),
                timeout: request.validUntil
            )
        )
        let capturingSigner = TonCapturingTransferSigner(base: signer)
        let signedBody = try transfer.signMessage(signer: capturingSigner)
        guard let signingPayloadHash = capturingSigner.signingPayloadHash,
              signingPayloadHash.count == 32
        else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        let externalMessage = Message.external(
            to: walletAddress,
            stateInit: includesStateInit ? wallet.stateInit : nil,
            body: signedBody
        )
        let rootCell = try Builder().store(externalMessage).endCell()
        let boc = try TonCanonicalBoc.serialize(root: rootCell)
        guard !boc.isEmpty, boc.count <= maximumBocBytes else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }

        return TonExternalMessageEnvelope(
            boc: boc,
            bocBase64: boc.base64EncodedString(),
            messageHashHex: rootCell.hash().tonHexString,
            signingPayloadHashHex: signingPayloadHash.tonHexString,
            publicKey: publicKey,
            walletAddress: walletAddress.toString(
                urlSafe: true,
                testOnly: request.network == .testnet,
                bounceable: false
            ),
            sequenceNumber: request.sequenceNumber,
            validUntil: request.validUntil,
            includesStateInit: includesStateInit
        )
    }
}

// MARK: - Amount, key and address validation

extension TonTransferTransactionBuilder {
    static func requiredBounceFlag(forRecipientAddress value: String, network: TonTransferNetwork = .mainnet) throws -> Bool {
        let recipient = try parseAddress(value, role: .recipient)
        if network == .mainnet { try validateMainnetAddress(recipient, role: .recipient) }
        guard supportedRecipientWorkchains.contains(recipient.address.workchain) else {
            throw TonTransferTransactionBuilderError.unsupportedWorkchain
        }
        guard let bounceable = recipient.bounceable else {
            throw TonTransferTransactionBuilderError.ambiguousBounceFlag
        }
        return bounceable
    }

    static func validateSupportedScope(
        asset: TonTransferAsset, network: TonTransferNetwork,
        jetton: TonJettonTransferDetails? = nil, tonConnect: TonConnectTransferRequest? = nil
    ) throws {
        if let tonConnect {
            guard asset == .tonConnect, jetton == nil, network == tonConnect.network else {
                throw TonTransferTransactionBuilderError.unsupportedAsset
            }
            return
        }
        guard network == .mainnet || asset == .nativeTon else {
            throw TonTransferTransactionBuilderError.unsupportedNetwork
        }
        switch asset {
        case .nativeTon: guard jetton == nil else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        case let .jetton(master): guard jetton?.masterAddress == master
            else { throw TonTransferTransactionBuilderError.unsupportedAsset }
        case .tonConnect: throw TonTransferTransactionBuilderError.unsupportedAsset
        }
    }

    private static func validatedPrivateKey(
        seed: Data
    ) throws -> Curve25519.Signing.PrivateKey {
        guard seed.count == privateKeyLength, seed.contains(where: { $0 != 0 }) else {
            throw TonTransferTransactionBuilderError.invalidPrivateKey
        }

        do {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        } catch {
            throw TonTransferTransactionBuilderError.invalidPrivateKey
        }
    }

    private static func validatePublicKey(_ publicKey: Data) throws {
        guard publicKey.count == publicKeyLength,
              publicKey.contains(where: { $0 != 0 }),
              (try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)) != nil
        else {
            throw TonTransferTransactionBuilderError.invalidPublicKey
        }
    }

    private static func messageBody(comment: String?) throws -> Cell {
        guard let comment else {
            // TonSwift's `Cell.empty` convenience value is created with `Cell.init()`,
            // which does not precompute its hash/depth arrays. Finalize an empty
            // builder instead so callers can safely bind the body by hash.
            return try Builder().endCell()
        }
        return try Builder()
            .store(int: 0, bits: 32)
            .writeSnakeData(Data(comment.utf8))
            .endCell()
    }

    static func parseAmount(_ value: String) throws -> BigUInt {
        let scalars = value.unicodeScalars
        guard !scalars.isEmpty,
              value.utf8.count <= maximumAmountDigits,
              scalars.allSatisfy({ (48 ... 57).contains($0.value) }),
              value == "0" || value.first != "0",
              let amount = BigUInt(value, radix: 10),
              amount > 0,
              amount <= maximumCoins
        else {
            throw TonTransferTransactionBuilderError.invalidAmount
        }

        return amount
    }

    private static func validateSequenceNumber(_ value: UInt64) throws {
        guard value <= UInt64(UInt32.max) else {
            throw TonTransferTransactionBuilderError.invalidSequenceNumber
        }
    }

    private static func validateExpiration(validUntil: UInt64, now: UInt64) throws {
        guard now <= UInt64(UInt32.max),
              validUntil <= UInt64(UInt32.max),
              validUntil > now
        else {
            throw TonTransferTransactionBuilderError.invalidExpiration
        }

        let lifetime = validUntil - now
        guard lifetime >= minimumLifetimeSeconds, lifetime <= maximumLifetimeSeconds else {
            throw TonTransferTransactionBuilderError.invalidExpiration
        }
    }

    static func validateComment(_ comment: String?) throws {
        guard let comment else {
            return
        }

        guard !comment.isEmpty,
              comment.utf8.count <= maximumCommentBytes,
              !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Data(comment.utf8) == Data(comment.precomposedStringWithCanonicalMapping.utf8),
              !comment.unicodeScalars.contains(where: isForbiddenCommentScalar)
        else {
            throw TonTransferTransactionBuilderError.invalidComment
        }
    }

    private static func isForbiddenCommentScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control,
             .format,
             .lineSeparator,
             .paragraphSeparator,
             .surrogate,
             .privateUse,
             .unassigned:
            return true
        default:
            break
        }

        switch scalar.value {
        case 0 ... 31,
             127 ... 159,
             0x200B ... 0x200F,
             0x202A ... 0x202E,
             0x2060 ... 0x206F,
             0xFEFF:
            return true
        default:
            return false
        }
    }

    private static func validateMainnetAddress(
        _ address: ParsedTonAddress,
        role: AddressRole
    ) throws {
        if address.testOnly {
            throw TonTransferTransactionBuilderError.testnetAddressNotAllowed
        }
        guard address.address.hash.count == 32 else {
            throw role.invalidError
        }
    }

    private static func parseAddress(
        _ value: String,
        role: AddressRole
    ) throws -> ParsedTonAddress {
        guard !value.isEmpty,
              value.utf8.count <= maximumAddressInputBytes,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            throw role.invalidError
        }

        do {
            if value.contains(":") {
                let address = try TonSwift.Address.parse(raw: value)
                guard address.toRaw() == value else {
                    throw role.invalidError
                }
                return ParsedTonAddress(
                    address: address,
                    testOnly: false,
                    bounceable: nil
                )
            }

            guard value.unicodeScalars.allSatisfy({
                (45 ... 45).contains($0.value) ||
                    (48 ... 57).contains($0.value) ||
                    (65 ... 90).contains($0.value) ||
                    (95 ... 95).contains($0.value) ||
                    (97 ... 122).contains($0.value)
            }) else {
                throw role.invalidError
            }

            let standardBase64 = value
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            guard let bytes = Data(base64Encoded: standardBase64), bytes.count == 36 else {
                throw role.invalidError
            }

            let tag = bytes[0]
            let testOnly = tag & 0x80 != 0
            let addressTag = tag & 0x7F
            guard addressTag == 0x11 || addressTag == 0x51 else {
                throw role.invalidError
            }
            let bounceable = addressTag == 0x11
            let address = try TonSwift.Address.parse(value)
            let canonical = address.toString(
                urlSafe: true,
                testOnly: testOnly,
                bounceable: bounceable
            )
            guard canonical == value else {
                throw role.invalidError
            }

            return ParsedTonAddress(
                address: address,
                testOnly: testOnly,
                bounceable: bounceable
            )
        } catch let error as TonTransferTransactionBuilderError {
            throw error
        } catch {
            throw role.invalidError
        }
    }
}

private final class TonCapturingTransferSigner: WalletTransferSigner {
    private let base: WalletTransferSigner
    private(set) var signingPayloadHash: Data?

    init(base: WalletTransferSigner) {
        self.base = base
    }

    func signMessage(_ message: Data) throws -> Data {
        guard signingPayloadHash == nil else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        signingPayloadHash = message
        return try base.signMessage(message)
    }
}

private struct TonFixedSignatureSigner: WalletTransferSigner {
    let signature: Data

    func signMessage(_: Data) throws -> Data {
        guard signature.count == 64 else {
            throw TonTransferTransactionBuilderError.invalidSignature
        }
        return signature
    }
}

private enum AddressRole {
    case sender
    case recipient

    var invalidError: TonTransferTransactionBuilderError {
        switch self {
        case .sender:
            return .invalidSenderAddress
        case .recipient:
            return .invalidRecipientAddress
        }
    }
}

private struct ParsedTonAddress {
    let address: TonSwift.Address
    let testOnly: Bool
    let bounceable: Bool?
}

extension Data {
    var tonHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

extension TonTransferTransactionBuilder {
    static func tonConnectAddress(_ value: String) throws -> (raw: String, bounce: Bool, testOnly: Bool) {
        let parsed = try parseAddress(value, role: .recipient)
        guard parsed.address.hash.count == 32, [Int8(0), Int8(-1)].contains(parsed.address.workchain) else {
            throw TonTransferTransactionBuilderError.unsupportedWorkchain
        }
        return (parsed.address.toRaw(), parsed.bounceable ?? true, parsed.testOnly)
    }

    static func tonConnectAmount(_ value: String) throws -> BigUInt {
        if value == "0" { return BigUInt(0) }
        return try parseAmount(value)
    }

    static func tonConnectBoc(_ base64: String) throws -> (base64: String, hash: String, cell: Cell) {
        guard !base64.isEmpty, base64.utf8.count <= maximumTonConnectBocBytes * 2,
              let data = Data(base64Encoded: base64), data.base64EncodedString() == base64 else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        let cell = try parseBoundedBoc(data, maximumBytes: maximumTonConnectBocBytes)
        let canonical = try TonCanonicalBoc.serialize(root: cell)
        return (canonical.base64EncodedString(), cell.hash().tonHexString, cell)
    }

    private struct BocPreflightReader {
        let bytes: [UInt8]
        var cursor = 0

        mutating func read(_ length: Int) throws -> Int {
            guard (1 ... 4).contains(length), cursor <= bytes.count - length else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }
            var result = 0
            for _ in 0 ..< length { result = (result << 8) | Int(bytes[cursor]); cursor += 1 }
            return result
        }
    }

    private static func validateBocCells(
        reader: inout BocPreflightReader, count: Int, sizeBytes: Int, payloadEnd: Int
    ) throws {
        var references: [[Int]] = []
        for index in 0 ..< count {
            guard reader.cursor <= payloadEnd - 2 else { throw TonTransferTransactionBuilderError.serializationFailed }
            let first = try reader.read(1), second = try reader.read(1)
            let refs = first & 7, size = (second + 1) / 2
            // Permit all four qualified exotic forms and their level masks. Stored-hash
            // descriptors are not decoded by the pinned SDK, so reject those explicitly.
            guard first & 0x10 == 0, refs <= 4, reader.cursor <= payloadEnd - size - refs * sizeBytes else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }
            if second & 1 != 0 {
                guard size > 0, reader.bytes[reader.cursor + size - 1] != 0, reader.bytes[reader.cursor + size - 1] != 0x80 else {
                    throw TonTransferTransactionBuilderError.serializationFailed
                }
            }
            if first & 8 != 0 {
                guard size >= 1,
                      (1 ... 4).contains(Int(reader.bytes[reader.cursor]))
                else { throw TonTransferTransactionBuilderError.serializationFailed }
            }
            reader.cursor += size
            var childIndexes: [Int] = []
            for _ in 0 ..< refs {
                let child = try reader.read(sizeBytes)
                guard child > index, child < count else { throw TonTransferTransactionBuilderError.serializationFailed }
                childIndexes.append(child)
            }
            references.append(childIndexes)
        }
        guard reader.cursor == payloadEnd else { throw TonTransferTransactionBuilderError.serializationFailed }
        var depths = Array(repeating: 0, count: count)
        for index in (0 ..< count).reversed() {
            depths[index] = (references[index].map { depths[$0] }.max() ?? -1) + 1
            guard depths[index] <= 128 else { throw TonTransferTransactionBuilderError.serializationFailed }
        }
    }

    /// TonSwift assumes its BOC reference/root indexes are in range. Check the wire
    /// structure before entering that parser, so malformed dapp input cannot trap.
    static func parseBoundedBoc(_ data: Data, maximumBytes: Int = maximumBocBytes) throws -> Cell {
        guard data.count >= 11, data.count <= maximumBytes else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        var reader = BocPreflightReader(bytes: Array(data))
        let magic = try reader.read(4)
        guard [0xB5EE_9C72, 0x68FF_65F3, 0xACC3_A728].contains(magic)
        else { throw TonTransferTransactionBuilderError.serializationFailed }
        let flags = try reader.read(1), offsetBytes = try reader.read(1)
        let legacy = magic != 0xB5EE_9C72
        let indexPresent = legacy || flags & 0x80 != 0
        let crcPresent = legacy ? magic == 0xACC3_A728 : flags & 0x40 != 0
        let sizeBytes = legacy ? flags : flags & 7
        guard legacy || flags & 0x38 == 0, (1 ... 4).contains(sizeBytes), (1 ... 4).contains(offsetBytes) else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        let count = try reader.read(sizeBytes), roots = try reader.read(sizeBytes), absent = try reader.read(sizeBytes)
        let cellBytes = try reader.read(offsetBytes)
        guard (1 ... 4096).contains(count), roots == 1, absent == 0, cellBytes >= count * 2,
              cellBytes <= maximumBytes else { throw TonTransferTransactionBuilderError.serializationFailed }
        let root = legacy ? 0 : try reader.read(sizeBytes)
        guard root < count else { throw TonTransferTransactionBuilderError.serializationFailed }
        if indexPresent {
            var previous = 0
            for _ in 0 ..< count {
                let index = try reader.read(offsetBytes)
                guard index >= previous,
                      index <= cellBytes else { throw TonTransferTransactionBuilderError.serializationFailed }
                previous = index
            }
        }
        let payloadStart = reader.cursor
        guard payloadStart <= reader.bytes.count - cellBytes,
              payloadStart + cellBytes + (crcPresent ? 4 : 0) == reader.bytes.count else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        let payloadEnd = payloadStart + cellBytes
        try validateBocCells(reader: &reader, count: count, sizeBytes: sizeBytes, payloadEnd: payloadEnd)
        let parsed = try Cell.fromBoc(src: data) // CRC is checked by TonSwift after bounded preflight.
        guard parsed.count == 1 else { throw TonTransferTransactionBuilderError.serializationFailed }
        return parsed[0]
    }
}

extension TonTransferTransactionBuilder {
    /// When a message signed at `now` for a website expires: when the website asked for, but never later than a payment
    /// of the wallet. The website keeps the signed message, and a TON account that was deleted counts from 0 again, so a
    /// message that lasts longer could pay the website a second time.
    static func tonConnectExpiration(requested: UInt64, now: UInt64) -> UInt64 {
        requested <= now ? requested : now + min(requested - now, maximumLifetimeSeconds)
    }

    /// `transaction` may expire before the website asked, see `tonConnectExpiration`. Records of versions that signed
    /// the website's own expiry are rebuilt here too, so only `buildAndSign` refuses a longer one.
    private static func buildTonConnect(
        _ connect: TonConnectTransferRequest, transaction: TonTransferTransactionRequest,
        publicKey: Data, signer: WalletTransferSigner, now: UInt64
    ) throws -> TonExternalMessageEnvelope {
        _ = try TonConnectTransferRequest.decodeCanonical(connect.canonicalData())
        guard transaction.asset == .tonConnect, transaction.network == connect.network,
              transaction.jetton == nil, transaction.comment == nil,
              transaction.senderAddress == connect.senderAddress,
              transaction.recipientAddress == connect.messages[0].recipientAddress,
              transaction.amountNanotons == connect.amountNanotons,
              transaction.bounce == connect.messages[0].bounce,
              transaction.validUntil <= connect.validUntil,
              publicKey == connect.publicKey else { throw TonTransferTransactionBuilderError.senderKeyMismatch }
        try validateSequenceNumber(transaction.sequenceNumber)
        guard transaction.validUntil > now, transaction.validUntil - now >= minimumLifetimeSeconds else {
            throw TonTransferTransactionBuilderError.invalidExpiration
        }
        let includeState = transaction.includeStateInit ?? (transaction.sequenceNumber == 0)
        guard !includeState || transaction.sequenceNumber == 0
        else { throw TonTransferTransactionBuilderError.invalidStateInitPolicy }
        let wallet = WalletV4R2(workchain: 0, publicKey: publicKey)
        let address = try wallet.address()
        let messages = try connect.messages.map { message -> MessageRelaxed in
            let state = try message.stateInitBocBase64.map { value -> StateInit in
                let slice = try tonConnectBoc(value).cell.beginParse()
                let result = try StateInit.loadFrom(slice: slice)
                try slice.endParse()
                return result
            }
            let body = try message.payloadBocBase64.map { try tonConnectBoc($0).cell } ?? messageBody(comment: nil)
            return .internal(
                to: try TonSwift.Address.parse(raw: message.recipientAddress),
                value: try tonConnectAmount(message.amountNanotons),
                bounce: message.bounce,
                stateInit: state,
                body: body
            )
        }
        let transfer = try wallet.createTransfer(args: WalletTransferData(
            seqno: transaction.sequenceNumber, messages: messages, sendMode: .walletDefault(),
            timeout: transaction.validUntil
        ))
        let capturing = TonCapturingTransferSigner(base: signer)
        let signed = try transfer.signMessage(signer: capturing)
        guard let hash = capturing.signingPayloadHash,
              hash.count == 32 else { throw TonTransferTransactionBuilderError.serializationFailed }
        let external = Message.external(to: address, stateInit: includeState ? wallet.stateInit : nil, body: signed)
        let root = try Builder().store(external).endCell()
        let boc = try TonCanonicalBoc.serialize(root: root)
        guard boc.count <= maximumTonConnectBocBytes
        else { throw TonTransferTransactionBuilderError.serializationFailed }
        return TonExternalMessageEnvelope(
            boc: boc, bocBase64: boc.base64EncodedString(), messageHashHex: root.hash().tonHexString,
            signingPayloadHashHex: hash.tonHexString, publicKey: publicKey,
            walletAddress: address.toString(urlSafe: true, testOnly: connect.network == .testnet, bounceable: false),
            sequenceNumber: transaction.sequenceNumber, validUntil: transaction.validUntil, includesStateInit: includeState
        )
    }
}

extension TonConnectTransferRequest {
    func canonicalData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decodeCanonical(_ data: Data) throws -> TonConnectTransferRequest {
        guard data.count <= 96 * 1024 else { throw TonTransferTransactionBuilderError.serializationFailed }
        let decoded = try JSONDecoder().decode(Self.self, from: data)
        let messages = try decoded.messages.map { original -> TonConnectTransferMessage in
            let address = try TonSwift.Address.parse(raw: original.recipientAddress)
            let validated = try TonConnectTransferMessage(
                recipientAddress: address.toString(
                    urlSafe: true,
                    testOnly: original.testOnly,
                    bounceable: original.bounce
                ),
                amountNanotons: original.amountNanotons,
                payloadBocBase64: original.payloadBocBase64, stateInitBocBase64: original.stateInitBocBase64
            )
            guard validated == original else { throw TonTransferTransactionBuilderError.serializationFailed }
            return validated
        }
        let validated = try Self(
            publicKey: decoded.publicKey,
            senderAddress: decoded.senderAddress,
            network: decoded.network,
            validUntil: decoded.validUntil,
            replayIdentifier: decoded.replayIdentifier,
            messages: messages
        )
        guard validated == decoded,
              try validated.canonicalData() == data
        else { throw TonTransferTransactionBuilderError.serializationFailed }
        return validated
    }

    func bindingHashHex() throws -> String {
        Data(SHA256.hash(data: try canonicalData())).tonHexString
    }
}
