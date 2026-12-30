import CryptoKit
import Foundation

enum PasskeyBackupGenerationError: Error, Equatable {
    case invalidContext
    case invalidFormat
    case contextMismatch
    case digestMismatch
}

/// The encrypted envelope of a generation and the binding it was sealed under. The file stores only
/// the creation time and schema of that binding; the wallet comes from the reader's authenticated head.
struct PasskeyBackupGenerationEnvelope: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let metadata: PasskeyBackupGenerationEnvelopeMetadata
    let encryptedPayload: Data

    init(metadata: PasskeyBackupGenerationEnvelopeMetadata, encryptedPayload: Data) throws {
        guard !encryptedPayload.isEmpty else { throw PasskeyBackupError.emptyEncryptedPayload }
        try PasskeyBackupEnvelopeV1Format.validateCanonicalEnvelope(encryptedPayload)
        self.metadata = metadata
        self.encryptedPayload = encryptedPayload
    }

    var description: String { "PasskeyBackupGenerationEnvelope(<redacted>)" }
    var debugDescription: String { description }
}

/// An immutable encrypted FPBKGEN2 candidate. Neither decoding nor a matching digest proves that the
/// backup can be opened. The Swift name predates FPBKGEN2; the bytes are version 2.
struct PasskeyBackupGenerationV1: CustomStringConvertible, CustomDebugStringConvertible {
    struct Context: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        let ownerSubject: String
        let backupNamespace: String
        let generationId: String
        let parentHeadRevision: Int64
        let parentHeadSha256: String?
        let keyEpoch: Int64
        let storageAccountBinding: String

        init(
            ownerSubject: String, backupNamespace: String, generationId: String,
            parentHeadRevision: Int64, parentHeadSha256: String?, keyEpoch: Int64,
            storageAccountBinding: String
        ) throws {
            guard Self.identifier(ownerSubject, prefix: "owner:"),
                  Self.identifier(backupNamespace, prefix: "backup:"),
                  Self.identifier(generationId, prefix: ""),
                  parentHeadRevision >= 0, keyEpoch >= 1,
                  (parentHeadRevision == 0) == (parentHeadSha256 == nil),
                  parentHeadSha256.map(Self.isDigest) ?? true,
                  Self.isDigest(storageAccountBinding) else {
                throw PasskeyBackupGenerationError.invalidContext
            }
            self.ownerSubject = ownerSubject
            self.backupNamespace = backupNamespace
            self.generationId = generationId
            self.parentHeadRevision = parentHeadRevision
            self.parentHeadSha256 = parentHeadSha256
            self.keyEpoch = keyEpoch
            self.storageAccountBinding = storageAccountBinding
        }

        var description: String { "PasskeyBackupGenerationV1.Context(<redacted>)" }
        var debugDescription: String { description }

        private static func identifier(_ value: String, prefix: String) -> Bool {
            guard value.hasPrefix(prefix) else { return false }
            let token = String(value.dropFirst(prefix.count))
            guard token.utf8.count == 43,
                  let decoded = try? PasskeyBackupContract.decodeBase64URL(token), decoded.count == 32 else {
                return false
            }
            return true
        }

        fileprivate static func isDigest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
        }
    }

    let context: Context
    let envelope: PasskeyBackupGenerationEnvelope
    let wrappers: [PasskeyBackupCredentialKeyWrapperRecord]

    init(
        context: Context, envelope: PasskeyBackupGenerationEnvelope,
        wrappers: [PasskeyBackupCredentialKeyWrapperRecord]
    ) throws {
        guard (1 ... 32).contains(wrappers.count) else { throw PasskeyBackupGenerationError.invalidFormat }
        let metadata = envelope.metadata
        let sorted = wrappers.sorted { $0.context.credentialId < $1.context.credentialId }
        guard Set(sorted.map { $0.context.credentialId }).count == sorted.count,
              sorted.allSatisfy({ $0.context.ownerSubject == context.ownerSubject &&
                      $0.context.keyEpoch == context.keyEpoch && $0.context.envelopeMetadata == metadata }) else {
            throw PasskeyBackupGenerationError.contextMismatch
        }
        self.context = context
        self.envelope = envelope
        self.wrappers = sorted
    }

    var description: String { "PasskeyBackupGenerationV1(<redacted>)" }
    var debugDescription: String { description }
}

/// FPBKGEN2, shared with Android. The bytes hold no Google account name, storage key or wallet ID.
/// Expected context and SHA-256 must come from an authenticated head or durable journal, and the
/// expected wallet from that head or the caller's own expected wallet identity.
enum PasskeyBackupGenerationV1Format {
    static let maximumBytes = 512 * 1024
    private static let version: UInt32 = 2
    private static let maximumTextBytes = 2048
    private static let maximumWrapperBytes = 8192
    private static let magic = Data("FPBKGEN2".utf8)

    static func sha256(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func storageAccountBinding(verifiedGoogleSubject: String) throws -> String {
        guard (1 ... 255).contains(verifiedGoogleSubject.utf8.count),
              verifiedGoogleSubject.utf8.allSatisfy({ (48 ... 57).contains($0) ||
                      (65 ... 90).contains($0) || (97 ... 122).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw PasskeyBackupGenerationError.invalidContext
        }
        return sha256(Data("FPBK-GOOGLE-SUB-v1\0".utf8) + Data(verifiedGoogleSubject.utf8))
    }

    static func encode(_ generation: PasskeyBackupGenerationV1) throws -> Data {
        let codec = PasskeyBackupCredentialKeyWrapper()
        return try encode(
            context: generation.context, createdAtMillis: generation.envelope.metadata.createdAtMillis,
            schemaVersion: generation.envelope.metadata.schemaVersion,
            payload: generation.envelope.encryptedPayload,
            wrappers: generation.wrappers.map { ($0.context.credentialId, codec.encodeRecord($0)) }
        )
    }

    /// Checks exact canonical bytes against a context and digest. The bytes name no wallet, so the
    /// check needs none; the local journal uses it before it holds a wallet identity.
    static func requireCanonical(
        _ bytes: Data, expectedContext: PasskeyBackupGenerationV1.Context, expectedSha256: String
    ) throws {
        _ = try parse(bytes, expectedContext: expectedContext, expectedSha256: expectedSha256)
    }

    /// A wrong expected wallet still decodes; it fails at unwrap and decryption, which bind it.
    static func decode(
        _ bytes: Data, expectedContext: PasskeyBackupGenerationV1.Context,
        expectedSha256: String, expectedWallet: PasskeyBackupExpectedWalletIdentity
    ) throws -> PasskeyBackupGenerationV1 {
        let parsed = try parse(bytes, expectedContext: expectedContext, expectedSha256: expectedSha256)
        let metadata = try PasskeyBackupGenerationEnvelopeMetadata(
            storageKey: expectedWallet.storageKey, walletId: expectedWallet.walletId,
            createdAtMillis: parsed.createdAtMillis, schemaVersion: parsed.schemaVersion
        )
        let codec = PasskeyBackupCredentialKeyWrapper()
        let wrappers = try parsed.wrappers.map { credentialId, record in
            try codec.decodeRecord(record, expectedContext: PasskeyBackupKeyWrapperContext(
                ownerSubject: parsed.context.ownerSubject, credentialId: credentialId,
                keyEpoch: parsed.context.keyEpoch, envelopeMetadata: metadata
            ))
        }
        let generation = try PasskeyBackupGenerationV1(
            context: parsed.context,
            envelope: PasskeyBackupGenerationEnvelope(metadata: metadata, encryptedPayload: parsed.payload),
            wrappers: wrappers
        )
        guard try encode(generation) == bytes else { throw PasskeyBackupGenerationError.invalidFormat }
        return generation
    }

    private struct Parsed {
        let context: PasskeyBackupGenerationV1.Context
        let createdAtMillis: Int64
        let schemaVersion: Int
        let payload: Data
        let wrappers: [(String, Data)]
    }

    private static func parse(
        _ bytes: Data, expectedContext: PasskeyBackupGenerationV1.Context, expectedSha256: String
    ) throws -> Parsed {
        guard (1 ... maximumBytes).contains(bytes.count),
              PasskeyBackupGenerationV1.Context.isDigest(expectedSha256) else {
            throw PasskeyBackupGenerationError.invalidFormat
        }
        guard sha256(bytes) == expectedSha256 else { throw PasskeyBackupGenerationError.digestMismatch }
        var reader = Reader(bytes)
        guard try reader.take(magic.count) == magic, try reader.uint32() == version else {
            throw PasskeyBackupGenerationError.invalidFormat
        }
        let owner = try reader.text()
        let namespace = try reader.text()
        let generationId = try reader.text()
        let revision = try reader.int64()
        let marker = try reader.take(1)[0]
        guard marker <= 1 else { throw PasskeyBackupGenerationError.invalidFormat }
        let parent = marker == 1 ? try hex(reader.take(32)) : nil
        let context = try PasskeyBackupGenerationV1.Context(
            ownerSubject: owner, backupNamespace: namespace, generationId: generationId,
            parentHeadRevision: revision, parentHeadSha256: parent,
            keyEpoch: reader.int64(), storageAccountBinding: hex(reader.take(32))
        )
        guard context == expectedContext else { throw PasskeyBackupGenerationError.contextMismatch }
        let created = try PasskeyBackupContract.validateCreatedAtMillis(reader.int64())
        let schema = try reader.uint32()
        guard schema == UInt32(PasskeyBackupContract.schemaVersion) else {
            throw PasskeyBackupError.unsupportedSchemaVersion(Int(schema))
        }
        let payload = try reader.bytes(maximum: maximumBytes)
        try PasskeyBackupEnvelopeV1Format.validateCanonicalEnvelope(payload)
        let wrappers = try parseWrappers(&reader)
        guard reader.remaining == 0 else { throw PasskeyBackupGenerationError.invalidFormat }
        let parsed = Parsed(
            context: context, createdAtMillis: created, schemaVersion: Int(schema), payload: payload, wrappers: wrappers
        )
        // Every field above has one encoding; re-encoding proves it without a wallet.
        guard try encode(
            context: context, createdAtMillis: created, schemaVersion: Int(schema), payload: payload, wrappers: wrappers
        ) == bytes else {
            throw PasskeyBackupGenerationError.invalidFormat
        }
        return parsed
    }

    /// One to 32 wrappers in strictly increasing credential order, each a canonical FPBKWRP2 record.
    private static func parseWrappers(_ reader: inout Reader) throws -> [(String, Data)] {
        let count = try reader.uint32()
        guard (1 ... 32).contains(Int(count)) else { throw PasskeyBackupGenerationError.invalidFormat }
        let codec = PasskeyBackupCredentialKeyWrapper()
        var wrappers: [(String, Data)] = []
        for _ in 0 ..< Int(count) {
            let credentialId = try reader.text()
            guard PasskeyBackupKeyWrapperContext.isCredentialId(credentialId),
                  wrappers.last.map({ $0.0 < credentialId }) ?? true else {
                throw PasskeyBackupGenerationError.invalidFormat
            }
            let record = try reader.bytes(maximum: maximumWrapperBytes)
            try codec.requireCanonicalRecord(record)
            wrappers.append((credentialId, record))
        }
        return wrappers
    }

    private static func encode(
        context: PasskeyBackupGenerationV1.Context, createdAtMillis: Int64, schemaVersion: Int,
        payload: Data, wrappers: [(String, Data)]
    ) throws -> Data {
        var data = magic
        append(version, to: &data)
        try appendText(context.ownerSubject, to: &data)
        try appendText(context.backupNamespace, to: &data)
        try appendText(context.generationId, to: &data)
        append(UInt64(context.parentHeadRevision), to: &data)
        data.append(context.parentHeadSha256 == nil ? 0 : 1)
        if let digest = context.parentHeadSha256 { data.append(try digestBytes(digest)) }
        append(UInt64(context.keyEpoch), to: &data)
        data.append(try digestBytes(context.storageAccountBinding))
        append(UInt64(createdAtMillis), to: &data)
        append(UInt32(schemaVersion), to: &data)
        try appendBytes(payload, maximum: maximumBytes, to: &data)
        append(UInt32(wrappers.count), to: &data)
        for (credentialId, record) in wrappers {
            try appendText(credentialId, to: &data)
            try appendBytes(record, maximum: maximumWrapperBytes, to: &data)
        }
        guard data.count <= maximumBytes else { throw PasskeyBackupGenerationError.invalidFormat }
        return data
    }

    private static func appendText(_ value: String, to data: inout Data) throws {
        try appendBytes(Data(value.utf8), maximum: maximumTextBytes, to: &data)
    }

    private static func appendBytes(_ bytes: Data, maximum: Int, to data: inout Data) throws {
        guard (1 ... maximum).contains(bytes.count) else { throw PasskeyBackupGenerationError.invalidFormat }
        append(UInt32(bytes.count), to: &data)
        data.append(bytes)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }

    private static func digestBytes(_ digest: String) throws -> Data {
        guard PasskeyBackupGenerationV1.Context.isDigest(digest) else {
            throw PasskeyBackupGenerationError.invalidFormat
        }
        var bytes = Data()
        for index in stride(from: 0, to: digest.utf8.count, by: 2) {
            let start = digest.index(digest.startIndex, offsetBy: index)
            let end = digest.index(start, offsetBy: 2)
            guard let byte = UInt8(digest[start ..< end], radix: 16) else {
                throw PasskeyBackupGenerationError.invalidFormat
            }
            bytes.append(byte)
        }
        return bytes
    }

    private static func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private struct Reader {
        private let bytes: Data
        private var offset = 0
        var remaining: Int { bytes.count - offset }

        init(_ bytes: Data) { self.bytes = bytes }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= remaining else { throw PasskeyBackupGenerationError.invalidFormat }
            defer { offset += count }
            return bytes.subdata(in: offset ..< offset + count)
        }

        mutating func uint32() throws -> UInt32 {
            try take(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }

        mutating func int64() throws -> Int64 {
            let value = try take(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard value <= UInt64(Int64.max) else { throw PasskeyBackupGenerationError.invalidFormat }
            return Int64(value)
        }

        mutating func bytes(maximum: Int) throws -> Data {
            let count = try uint32()
            guard count > 0, Int(count) <= maximum, Int(count) <= remaining else {
                throw PasskeyBackupGenerationError.invalidFormat
            }
            return try take(Int(count))
        }

        mutating func text() throws -> String {
            let value = try bytes(maximum: maximumTextBytes)
            guard let decoded = String(data: value, encoding: .utf8) else {
                throw PasskeyBackupGenerationError.invalidFormat
            }
            return decoded
        }
    }
}
