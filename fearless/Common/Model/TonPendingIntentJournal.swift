import CryptoKit
import Foundation
import SoraKeystore
import TonSwift

enum TonPendingIntentJournalError: Error, Equatable {
    case unavailable
    case corrupted
    case conflict
}

protocol TonPendingIntentJournaling: Sendable {
    func load(senderRaw: String) throws -> TonPendingSignedIntent?
    func save(_ pending: TonPendingSignedIntent) throws
    func delete(senderRaw: String, expectedMessageHashHex: String) throws
}

private extension TonPendingSignedIntent {
    var journalPhaseRank: Int {
        if confirmed {
            return 2
        }
        return emulation == nil ? 0 : 1
    }

    func hasSameBearer(as other: TonPendingSignedIntent) -> Bool {
        identity == other.identity &&
            intent == other.intent &&
            message == other.message &&
            walletState == other.walletState &&
            feeQuote == other.feeQuote
    }
}

/// Thread-safe test/local store. Production uses `TonKeychainPendingIntentJournal`.
final class TonInMemoryPendingIntentJournal: TonPendingIntentJournaling, @unchecked Sendable {
    private let lock = NSLock()
    private var pendingBySender: [String: TonPendingSignedIntent] = [:]

    func load(senderRaw: String) throws -> TonPendingSignedIntent? {
        lock.lock()
        defer { lock.unlock() }
        return pendingBySender[senderRaw]
    }

    func save(_ pending: TonPendingSignedIntent) throws {
        lock.lock()
        defer { lock.unlock() }
        if let existing = pendingBySender[pending.identity.coordinationKey] {
            guard pending.hasSameBearer(as: existing),
                  pending.journalPhaseRank >= existing.journalPhaseRank
            else {
                throw TonPendingIntentJournalError.conflict
            }
        }
        pendingBySender[pending.identity.coordinationKey] = pending
    }

    func delete(senderRaw: String, expectedMessageHashHex: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let existing = pendingBySender[senderRaw] else {
            return
        }
        guard existing.message.messageHashHex == expectedMessageHashHex else {
            throw TonPendingIntentJournalError.conflict
        }
        pendingBySender.removeValue(forKey: senderRaw)
    }
}

/// Device-local, non-migrating storage for an already-signed bearer BOC. No mnemonic,
/// passphrase, seed, or private key is ever encoded in this record.
final class TonKeychainPendingIntentJournal: TonPendingIntentJournaling, @unchecked Sendable {
    private static let identifierPrefix = "jp.co.soramitsu.fearless.ton.pending.v1."
    private let keystore: KeystoreProtocol

    init(keystore: KeystoreProtocol = Keychain()) {
        self.keystore = keystore
    }

    func load(senderRaw: String) throws -> TonPendingSignedIntent? {
        let identifier = try keyIdentifier(senderRaw: senderRaw)
        do {
            guard try keystore.checkKey(for: identifier) else {
                return nil
            }
            let data = try keystore.fetchKey(for: identifier)
            return try TonPendingIntentJournalCodec.decode(
                data,
                expectedSenderRaw: senderRaw
            )
        } catch let error as TonPendingIntentJournalError {
            throw error
        } catch KeystoreError.noKeyFound {
            return nil
        } catch {
            throw TonPendingIntentJournalError.unavailable
        }
    }

    func save(_ pending: TonPendingSignedIntent) throws {
        let identifier = try keyIdentifier(senderRaw: pending.identity.coordinationKey)
        if let existing = try load(senderRaw: pending.identity.coordinationKey) {
            guard pending.hasSameBearer(as: existing),
                  pending.journalPhaseRank >= existing.journalPhaseRank
            else {
                throw TonPendingIntentJournalError.conflict
            }
        }
        let data = try TonPendingIntentJournalCodec.encode(pending)
        do {
            try keystore.saveKey(data, with: identifier)
        } catch {
            throw TonPendingIntentJournalError.unavailable
        }
    }

    func delete(senderRaw: String, expectedMessageHashHex: String) throws {
        let identifier = try keyIdentifier(senderRaw: senderRaw)
        guard let existing = try load(senderRaw: senderRaw) else {
            return
        }
        guard existing.message.messageHashHex == expectedMessageHashHex else {
            throw TonPendingIntentJournalError.conflict
        }
        do {
            try keystore.deleteKey(for: identifier)
        } catch KeystoreError.noKeyFound {
            return
        } catch {
            throw TonPendingIntentJournalError.unavailable
        }
    }

    private func keyIdentifier(senderRaw: String) throws -> String {
        let rawAddress = senderRaw.hasPrefix("testnet:") ? String(senderRaw.dropFirst(8)) : senderRaw
        guard let address = try? TonSwift.Address.parse(raw: rawAddress),
              address.toRaw() == rawAddress,
              address.workchain == 0
        else {
            throw TonPendingIntentJournalError.corrupted
        }
        let digest = Data(SHA256.hash(data: Data(senderRaw.utf8)))
            .map { String(format: "%02x", $0) }
            .joined()
        return Self.identifierPrefix + digest
    }
}

enum TonPendingIntentJournalCodec {
    static let maximumRecordBytes = 512 * 1024
    private static let schemaVersion: UInt8 = 1

    private struct Record: Codable {
        let schemaVersion: UInt8
        let phase: String
        let asset: String
        let network: String
        let senderRaw: String
        let recipientRaw: String
        let amountNanotons: String
        let bounce: Bool
        let comment: String?
        let jettonMasterRaw: String?
        let jettonRecipientRaw: String?
        let jettonAmount: String?
        let tonConnectRequestBase64: String?
        let tonConnectEffectsBase64: String?
        let publicKeyBase64: String
        let walletSequenceNumber: UInt64
        let walletIsInitialized: Bool
        let templateCreatedAt: UInt64
        let quoteIssuedAt: UInt64
        let quoteExpiresAt: UInt64
        let quoteEndpointOrigin: String
        let quoteIDHex: String
        let quotedFeeNanotons: UInt64
        let unsignedBocBase64: String
        let signedBocBase64: String
        let signedMessageHashHex: String
        let signedEmulationAccepted: Bool?
        let signedEmulationFeeNanotons: UInt64?
    }

    private enum RecordEncodingOrder {
        case utf8Lexicographic
        case legacyFoundation17
    }

    private enum JSONScalar {
        case boolean(Bool)
        case string(String)
        case unsigned(UInt64)
    }

    static func decode(
        _ data: Data,
        expectedSenderRaw: String
    ) throws -> TonPendingSignedIntent {
        do {
            let payload = try decodePayload(data, expectedSenderRaw: expectedSenderRaw)
            let record = payload.record
            let publicKey = payload.publicKey
            let unsignedBoc = payload.unsignedBoc
            let signedBoc = payload.signedBoc
            let (requestDetails, effects) = try decodeRequest(record, publicKey: publicKey)
            let asset = requestDetails.asset
            let connect = requestDetails.tonConnect
            let jetton = requestDetails.jetton
            let identity = try TonTransferIntentIdentity(request: requestDetails)
            let intent = try TonEmulationIntent(request: requestDetails)
            let walletState = TonWalletRemoteState(
                sequenceNumber: record.walletSequenceNumber,
                isInitialized: record.walletIsInitialized
            )
            guard walletState.isInitialized || walletState.sequenceNumber == 0 else {
                throw TonPendingIntentJournalError.corrupted
            }
            let transactionRequest = try TonTransferTransactionRequest(
                asset: asset,
                network: connect?.network ?? .mainnet,
                senderAddress: identity.sender,
                recipientAddress: identity.recipient,
                amountNanotons: identity.amountNanotons,
                sequenceNumber: walletState.sequenceNumber,
                includeStateInit: !walletState.isInitialized,
                validUntil: signedValidUntil(signedBoc),
                bounce: identity.bounce,
                comment: identity.comment,
                jetton: jetton,
                tonConnect: connect
            )

            let rebuiltUnsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(
                request: transactionRequest,
                publicKey: publicKey,
                now: record.templateCreatedAt
            )
            guard rebuiltUnsigned.boc == unsignedBoc else {
                throw TonPendingIntentJournalError.corrupted
            }
            let quote = try TonTransferFeeQuote(
                expectedQuoteIDHex: record.quoteIDHex,
                templateCreatedAt: record.templateCreatedAt,
                issuedAt: record.quoteIssuedAt,
                expiresAt: record.quoteExpiresAt,
                endpointOrigin: record.quoteEndpointOrigin,
                publicKey: publicKey,
                identity: identity,
                intent: intent,
                transactionRequest: transactionRequest,
                walletState: walletState,
                unsignedMessage: rebuiltUnsigned,
                feeNanotons: record.quotedFeeNanotons,
                executionEffects: effects
            )

            let rebuiltSigned = try verifySignedMessage(
                record: record, signedBoc: signedBoc, quote: quote
            )
            let (emulation, confirmed) = try decodePhase(record, quote: quote, effects: effects)

            return TonPendingSignedIntent(
                identity: identity,
                intent: intent,
                message: rebuiltSigned,
                walletState: walletState,
                feeQuote: quote,
                emulation: emulation,
                confirmed: confirmed
            )
        } catch let error as TonPendingIntentJournalError {
            throw error
        } catch {
            throw TonPendingIntentJournalError.corrupted
        }
    }

    private static func signedValidUntil(_ boc: Data) throws -> UInt64 {
        let root = try TonTransferTransactionBuilder.parseBoundedBoc(
            boc,
            maximumBytes: TonTransferTransactionBuilder.maximumTonConnectBocBytes
        )
        let message = try Message.loadFrom(slice: root.beginParse())
        let body = try message.body.beginParse()
        _ = try body.loadBytes(64)
        _ = try body.loadUint(bits: 32)
        return try body.loadUint(bits: 32)
    }

    private static func decodeCanonicalBase64(_ value: String) throws -> Data {
        guard !value.isEmpty,
              value.utf8.count <= maximumRecordBytes * 2,
              let data = Data(base64Encoded: value),
              data.base64EncodedString() == value
        else {
            throw TonPendingIntentJournalError.corrupted
        }
        return data
    }

    private static func isLowercaseHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { byte in
            (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
        }
    }

    private static func strictHexData(_ value: String) -> Data? {
        guard value.utf8.count.isMultiple(of: 2),
              value.utf8.allSatisfy({ byte in
                  (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
              })
        else {
            return nil
        }
        var result = Data()
        result.reserveCapacity(value.utf8.count / 2)
        let bytes = Array(value.utf8)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            func nibble(_ byte: UInt8) -> UInt8 {
                byte <= 57 ? byte - 48 : byte - 87
            }
            result.append(nibble(bytes[index]) << 4 | nibble(bytes[index + 1]))
        }
        return result
    }
}

// MARK: - Canonical pending intent encoding

extension TonPendingIntentJournalCodec {
    static func encode(_ pending: TonPendingSignedIntent) throws -> Data {
        guard let quote = pending.feeQuote else {
            throw TonPendingIntentJournalError.corrupted
        }
        let phase: String
        let accepted: Bool?
        let fee: UInt64?
        if pending.confirmed {
            phase = "confirmed"
            if let emulation = pending.emulation {
                guard emulation.accepted,
                      emulation.totalFeeNanotons == quote.feeNanotons,
                      emulation.executionEffects == quote.executionEffects
                else {
                    throw TonPendingIntentJournalError.corrupted
                }
                accepted = true
                fee = emulation.totalFeeNanotons
            } else {
                accepted = nil
                fee = nil
            }
        } else if let emulation = pending.emulation {
            guard emulation.accepted,
                  emulation.totalFeeNanotons == quote.feeNanotons,
                  emulation.executionEffects == quote.executionEffects
            else {
                throw TonPendingIntentJournalError.corrupted
            }
            phase = "emulated"
            accepted = true
            fee = emulation.totalFeeNanotons
        } else {
            phase = "possiblyExposed"
            accepted = nil
            fee = nil
        }

        let record = try Record(
            schemaVersion: schemaVersion,
            phase: phase,
            asset: pending.identity
                .tonConnect != nil ? "ton-connect" : (pending.identity.jetton == nil ? "native-ton" : "jetton"),
            network: pending.identity.network.rawValue,
            senderRaw: pending.identity.sender,
            recipientRaw: pending.identity.recipient,
            amountNanotons: pending.identity.amountNanotons,
            bounce: pending.identity.bounce,
            comment: pending.identity.comment,
            jettonMasterRaw: pending.identity.jetton?.masterAddress,
            jettonRecipientRaw: pending.identity.jetton?.recipientAddress,
            jettonAmount: pending.identity.jetton?.amount,
            tonConnectRequestBase64: pending.identity.tonConnect?.canonicalData().base64EncodedString(),
            tonConnectEffectsBase64: quote.executionEffects?.actionsData.base64EncodedString(),
            publicKeyBase64: quote.publicKey.base64EncodedString(),
            walletSequenceNumber: pending.walletState.sequenceNumber,
            walletIsInitialized: pending.walletState.isInitialized,
            templateCreatedAt: quote.templateCreatedAt,
            quoteIssuedAt: quote.issuedAt,
            quoteExpiresAt: quote.expiresAt,
            quoteEndpointOrigin: quote.endpointOrigin,
            quoteIDHex: quote.quoteIDHex,
            quotedFeeNanotons: quote.feeNanotons,
            unsignedBocBase64: quote.unsignedMessage.bocBase64,
            signedBocBase64: pending.message.bocBase64,
            signedMessageHashHex: pending.message.messageHashHex,
            signedEmulationAccepted: accepted,
            signedEmulationFeeNanotons: fee
        )
        let data = encodeRecord(record, order: .utf8Lexicographic)
        guard !data.isEmpty, data.count <= maximumRecordBytes else {
            throw TonPendingIntentJournalError.corrupted
        }
        // Encode is also a validation boundary, not merely serialization.
        _ = try decode(data, expectedSenderRaw: pending.identity.coordinationKey)
        return data
    }
}

// MARK: - Canonical JSON record encoding

extension TonPendingIntentJournalCodec {
    private static func encodeRecord(
        _ record: Record,
        order: RecordEncodingOrder
    ) -> Data {
        var fields: [(String, JSONScalar)] = [
            ("schemaVersion", .unsigned(UInt64(record.schemaVersion))),
            ("phase", .string(record.phase)),
            ("asset", .string(record.asset)),
            ("network", .string(record.network)),
            ("senderRaw", .string(record.senderRaw)),
            ("recipientRaw", .string(record.recipientRaw)),
            ("amountNanotons", .string(record.amountNanotons)),
            ("bounce", .boolean(record.bounce)),
            ("publicKeyBase64", .string(record.publicKeyBase64)),
            ("walletSequenceNumber", .unsigned(record.walletSequenceNumber)),
            ("walletIsInitialized", .boolean(record.walletIsInitialized)),
            ("templateCreatedAt", .unsigned(record.templateCreatedAt)),
            ("quoteIssuedAt", .unsigned(record.quoteIssuedAt)),
            ("quoteExpiresAt", .unsigned(record.quoteExpiresAt)),
            ("quoteEndpointOrigin", .string(record.quoteEndpointOrigin)),
            ("quoteIDHex", .string(record.quoteIDHex)),
            ("quotedFeeNanotons", .unsigned(record.quotedFeeNanotons)),
            ("unsignedBocBase64", .string(record.unsignedBocBase64)),
            ("signedBocBase64", .string(record.signedBocBase64)),
            ("signedMessageHashHex", .string(record.signedMessageHashHex))
        ]
        if let connect = record.tonConnectRequestBase64 {
            fields.append(("tonConnectRequestBase64", .string(connect)))
        }
        if let effects = record.tonConnectEffectsBase64 {
            fields.append(("tonConnectEffectsBase64", .string(effects)))
        }
        if let master = record.jettonMasterRaw {
            fields.append(("jettonMasterRaw", .string(master)))
        }
        if let recipient = record.jettonRecipientRaw {
            fields.append(("jettonRecipientRaw", .string(recipient)))
        }
        if let amount = record.jettonAmount {
            fields.append(("jettonAmount", .string(amount)))
        }
        if let comment = record.comment {
            fields.append(("comment", .string(comment)))
        }
        if let accepted = record.signedEmulationAccepted {
            fields.append(("signedEmulationAccepted", .boolean(accepted)))
        }
        if let fee = record.signedEmulationFeeNanotons {
            fields.append(("signedEmulationFeeNanotons", .unsigned(fee)))
        }

        fields.sort { lhs, rhs in
            lhs.0.utf8.lexicographicallyPrecedes(rhs.0.utf8)
        }
        if order == .legacyFoundation17,
           let quotedFeeIndex = fields.firstIndex(where: { $0.0 == "quotedFeeNanotons" }),
           let endpointIndex = fields.firstIndex(where: { $0.0 == "quoteEndpointOrigin" }) {
            let quotedFee = fields.remove(at: quotedFeeIndex)
            fields.insert(quotedFee, at: endpointIndex)
        }

        var data = Data()
        data.append(0x7B)
        for (index, field) in fields.enumerated() {
            if index > 0 {
                data.append(0x2C)
            }
            appendJSONString(field.0, to: &data)
            data.append(0x3A)
            switch field.1 {
            case let .boolean(value):
                data.append(contentsOf: (value ? "true" : "false").utf8)
            case let .string(value):
                appendJSONString(value, to: &data)
            case let .unsigned(value):
                data.append(contentsOf: String(value).utf8)
            }
        }
        data.append(0x7D)
        return data
    }

    private static func appendJSONString(_ value: String, to data: inout Data) {
        let hexadecimal = Array("0123456789abcdef".utf8)
        data.append(0x22)
        for byte in value.utf8 {
            switch byte {
            case 0x08:
                data.append(contentsOf: "\\b".utf8)
            case 0x09:
                data.append(contentsOf: "\\t".utf8)
            case 0x0A:
                data.append(contentsOf: "\\n".utf8)
            case 0x0C:
                data.append(contentsOf: "\\f".utf8)
            case 0x0D:
                data.append(contentsOf: "\\r".utf8)
            case 0x22:
                data.append(contentsOf: "\\\"".utf8)
            case 0x5C:
                data.append(contentsOf: "\\\\".utf8)
            case 0x00 ... 0x1F:
                data.append(contentsOf: "\\u00".utf8)
                data.append(hexadecimal[Int(byte >> 4)])
                data.append(hexadecimal[Int(byte & 0x0F)])
            default:
                data.append(byte)
            }
        }
        data.append(0x22)
    }
}

// MARK: - Validated journal record components

extension TonPendingIntentJournalCodec {
    private struct DecodedPayload {
        let record: Record
        let publicKey: Data
        let unsignedBoc: Data
        let signedBoc: Data
    }

    private static func decodePayload(_ data: Data, expectedSenderRaw: String) throws -> DecodedPayload {
        guard !data.isEmpty, data.count <= maximumRecordBytes else {
            throw TonPendingIntentJournalError.corrupted
        }
        let record = try JSONDecoder().decode(Record.self, from: data)
        let canonicalData = encodeRecord(record, order: .utf8Lexicographic)
        let legacyData = encodeRecord(record, order: .legacyFoundation17)
        guard data == canonicalData || data == legacyData,
              record.schemaVersion == schemaVersion,
              ["native-ton", "jetton", "ton-connect"].contains(record.asset),
              record.network == (expectedSenderRaw.hasPrefix("testnet:") ? "testnet" : "mainnet"),
              record
                  .senderRaw ==
                  (
                      expectedSenderRaw
                          .hasPrefix("testnet:") ? String(expectedSenderRaw.dropFirst(8)) : expectedSenderRaw
                  ),
              isLowercaseHash(record.quoteIDHex),
              isLowercaseHash(record.signedMessageHashHex)
        else {
            throw TonPendingIntentJournalError.corrupted
        }

        let publicKey = try decodeCanonicalBase64(record.publicKeyBase64)
        let unsignedBoc = try decodeCanonicalBase64(record.unsignedBocBase64)
        let signedBoc = try decodeCanonicalBase64(record.signedBocBase64)
        guard publicKey.count == 32,
              publicKey.contains(where: { $0 != 0 }),
              !unsignedBoc.isEmpty,
              unsignedBoc
                  .count <=
                  (
                      record.asset == "ton-connect" ? TonTransferTransactionBuilder
                          .maximumTonConnectBocBytes : TonTransferTransactionBuilder.maximumBocBytes
                  ),
              !signedBoc.isEmpty,
              signedBoc
                  .count <=
                  (
                      record.asset == "ton-connect" ? TonTransferTransactionBuilder
                          .maximumTonConnectBocBytes : TonTransferTransactionBuilder.maximumBocBytes
                  ),
              let sender = try? TonSwift.Address.parse(raw: record.senderRaw),
              sender.toRaw() == record.senderRaw,
              sender.workchain == 0,
              let recipient = try? TonSwift.Address.parse(raw: record.recipientRaw),
              recipient.toRaw() == record.recipientRaw,
              [Int8(0), Int8(-1)].contains(recipient.workchain),
              record.asset == "ton-connect" || sender != recipient
        else {
            throw TonPendingIntentJournalError.corrupted
        }
        let wallet = WalletV4R2(workchain: 0, publicKey: publicKey)
        guard try wallet.address() == sender else {
            throw TonPendingIntentJournalError.corrupted
        }

        return DecodedPayload(record: record, publicKey: publicKey, unsignedBoc: unsignedBoc, signedBoc: signedBoc)
    }

    private static func decodeRequest(
        _ record: Record, publicKey: Data
    ) throws -> (TonNativeSendRequest, TonConnectExecutionEffects?) {
        let jetton: TonJettonTransferDetails?
        if record.asset == "jetton" {
            guard let master = record.jettonMasterRaw, let recipient = record.jettonRecipientRaw,
                  let amount = record.jettonAmount else { throw TonPendingIntentJournalError.corrupted }
            let details = try TonJettonTransferDetails(
                masterAddress: master,
                recipientAddress: recipient,
                amount: amount
            )
            guard details.masterAddress == master, details.recipientAddress == recipient else {
                throw TonPendingIntentJournalError.corrupted
            }
            jetton = details
        } else {
            guard record.jettonMasterRaw == nil, record.jettonRecipientRaw == nil, record.jettonAmount == nil else {
                throw TonPendingIntentJournalError.corrupted
            }
            jetton = nil
        }
        let connect: TonConnectTransferRequest?
        let effects: TonConnectExecutionEffects?
        if record.asset == "ton-connect" {
            guard let encoded = record.tonConnectRequestBase64,
                  let predicted = record.tonConnectEffectsBase64
            else { throw TonPendingIntentJournalError.corrupted }
            connect = try TonConnectTransferRequest.decodeCanonical(decodeCanonicalBase64(encoded))
            effects = try TonConnectExecutionEffects(actionsData: decodeCanonicalBase64(predicted))
            guard connect?.network.rawValue == record.network,
                  connect?.publicKey == publicKey else { throw TonPendingIntentJournalError.corrupted }
        } else {
            guard record.tonConnectRequestBase64 == nil, record.tonConnectEffectsBase64 == nil,
                  record.network == "mainnet" else { throw TonPendingIntentJournalError.corrupted }
            connect = nil
            effects = nil
        }
        let asset: TonTransferAsset = connect != nil ? .tonConnect :
            (jetton.map { .jetton(masterAddress: $0.masterAddress) } ?? .nativeTon)
        let requestDetails = TonNativeSendRequest(
            asset: asset,
            network: connect?.network ?? .mainnet,
            mnemonic: "",
            senderAddress: record.senderRaw,
            recipientAddress: record.recipientRaw,
            amountNanotons: record.amountNanotons,
            bounce: record.bounce,
            comment: record.comment,
            jetton: jetton,
            tonConnect: connect
        )
        return (requestDetails, effects)
    }

    private static func verifySignedMessage(
        record: Record, signedBoc: Data, quote: TonTransferFeeQuote
    ) throws -> TonSignedExternalMessage {
        let identity = quote.identity
        let intent = quote.intent
        let walletState = quote.walletState
        let transactionRequest = quote.transactionRequest
        let publicKey = quote.publicKey
        let connect = identity.tonConnect
        let inspection = try TonTransferTransactionBuilder.inspectSignedMessage(signedBoc, tonConnect: connect)
        guard inspection.messageHashHex == record.signedMessageHashHex,
              inspection.walletAddress == identity.sender,
              inspection.recipientAddress == identity.recipient,
              inspection.amountNanotons == identity.amountNanotons,
              inspection.sequenceNumber == walletState.sequenceNumber,
              inspection.validUntil == transactionRequest.validUntil,
              inspection.includesStateInit == !walletState.isInitialized,
              inspection.bounce == identity.bounce,
              inspection.messageBodyHashHex == intent.messageBodyHashHex,
              let signingHash = strictHexData(inspection.signingPayloadHashHex),
              signingHash.count == 32,
              try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
                  .isValidSignature(inspection.signature, for: signingHash)
        else {
            throw TonPendingIntentJournalError.corrupted
        }
        let rebuiltSigned = try TonTransferTransactionBuilder.rebuildSignedMessage(
            request: transactionRequest,
            publicKey: publicKey,
            signature: inspection.signature,
            now: record.templateCreatedAt
        )
        guard rebuiltSigned.boc == signedBoc,
              rebuiltSigned.messageHashHex == record.signedMessageHashHex,
              rebuiltSigned.signingPayloadHashHex == quote.unsignedMessage.signingPayloadHashHex
        else {
            throw TonPendingIntentJournalError.corrupted
        }

        return rebuiltSigned
    }

    private static func decodePhase(
        _ record: Record, quote: TonTransferFeeQuote, effects: TonConnectExecutionEffects?
    ) throws -> (TonEmulationResult?, Bool) {
        let emulation: TonEmulationResult?
        let confirmed: Bool
        switch record.phase {
        case "possiblyExposed":
            guard record.signedEmulationAccepted == nil,
                  record.signedEmulationFeeNanotons == nil
            else {
                throw TonPendingIntentJournalError.corrupted
            }
            emulation = nil
            confirmed = false
        case "emulated":
            guard record.signedEmulationAccepted == true,
                  record.signedEmulationFeeNanotons == quote.feeNanotons
            else {
                throw TonPendingIntentJournalError.corrupted
            }
            emulation = TonEmulationResult(
                accepted: true,
                totalFeeNanotons: record.signedEmulationFeeNanotons,
                executionEffects: effects
            )
            confirmed = false
        case "confirmed":
            if record.signedEmulationAccepted == nil,
               record.signedEmulationFeeNanotons == nil {
                emulation = nil
            } else {
                guard record.signedEmulationAccepted == true,
                      record.signedEmulationFeeNanotons == quote.feeNanotons
                else {
                    throw TonPendingIntentJournalError.corrupted
                }
                emulation = TonEmulationResult(
                    accepted: true,
                    totalFeeNanotons: record.signedEmulationFeeNanotons,
                    executionEffects: effects
                )
            }
            confirmed = true
        default:
            throw TonPendingIntentJournalError.corrupted
        }

        return (emulation, confirmed)
    }
}
