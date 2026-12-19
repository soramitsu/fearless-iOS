import BigInt
import CryptoKit
import Foundation
import IrohaCrypto

/// One global, non-sponsored XOR payment. No arbitrary instruction, nonce, metadata or custom fee currency.
public struct NativeXorTransfer: Sendable {
    public enum Ledger: String, CaseIterable, Sendable {
        case taira, minamoto

        public var genesis: String {
            switch self {
            case .taira: return "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774"
            case .minamoto: return "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"
            }
        }
        public var networkID: Data { NativeXorTransfer.bytes(String(genesis.dropFirst(5).prefix(64))) }
        public var prefix: Int { self == .taira ? 369 : 753 }
        public var origin: String { self == .taira ? "https://taira.sora.org" : "https://minamoto.sora.org" }
        public var xor: String { self == .taira ? "6TEAJqbb8oEPmLncoNiMRbLEK6tw" : "6QkzMtaz7jvBUWnMcuqmR59X4JU2" }
        // The 16-byte definition IDs inside the two pinned, checksummed v1 asset literals.
        var definition: Data {
            NativeXorTransfer.bytes(self == .taira ? "875a0dfb5998416792b16e308295372d" : "844c0002fbca456cba2c2788069df000")
        }
    }

    public struct Capabilities: Decodable {
        let data_model_version: Int
        let signed_transaction_schema_hash_hex: String
    }

    public struct Parameters: Decodable {
        struct Fees: Decodable {
            struct Terms: Decodable {
                let base_fee, fee_asset_id, per_byte_fee, per_gas_unit_fee, per_instruction_fee: String
            }
            let id: String
            let payload: Terms
        }
        struct Custom: Decodable { let root_fees_v1: Fees }
        let custom: Custom
    }

    /// One Transfer instruction costs 180 gas on the reviewed v4 deployment.
    /// Never sign under changed pricing or an unrecognized transaction schema.
    public static let feeLimit = "0.01"
    public static let feeUnits: UInt64 = 10_000_000

    public static func verify(ledger: Ledger, capabilities: Capabilities, parameters: Parameters) throws {
        guard capabilities.data_model_version == 4,
              capabilities.signed_transaction_schema_hash_hex == "7ab5ff9c572efb316deac478f19209c5" else {
            throw Failure.unsupportedDeployment
        }
        let policy = parameters.custom.root_fees_v1
        let terms = policy.payload
        guard policy.id == "root_fees_v1", terms.fee_asset_id == ledger.xor, terms.base_fee == "0",
              terms.per_byte_fee == "0", terms.per_gas_unit_fee == "0.00005", terms.per_instruction_fee == "0.001" else {
            throw Failure.unavailableFee
        }
    }

    /// An external transaction and its entrypoint share one canonical identity.
    public static func isTransactionHash(_ hash: String) -> Bool {
        guard let last = hash.utf8.last, "13579bdf".utf8.contains(last) else { return false }
        return matches(hash: hash, reported: hash)
    }

    public static func matchesReceipt(hash: String, entrypoint: String?, signed: String?, legacy: String?) -> Bool {
        isTransactionHash(hash) && matches(hash: hash, reported: entrypoint) &&
            matches(hash: hash, reported: signed) && (legacy == nil || matches(hash: hash, reported: legacy))
    }

    public static func matches(hash: String, reported: String?) -> Bool {
        guard let reported, hash.utf8.count == 64, hash.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }) else { return false }
        if hash == reported.lowercased() { return true }
        let literal = "hash:" + hash.uppercased()
        var crc: UInt16 = 0xFFFF
        for byte in literal.utf8 {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return reported == literal + String(format: "#%04X", crc)
    }

    public enum Failure: Error { case invalidPayment, incorrectSignature, expired, unsupportedDeployment, unavailableFee }
    public let ledger: Ledger
    public let payload: Data
    public let sender: Data
    public let recipient: Data
    public let amount: String
    public let fee: String
    public let created: UInt64
    public let payloadHash: Data
    public let transactionHash: String
    public static let ttl: UInt64 = 60_000

    public init(ledger: Ledger, sender: Data, recipient: Data, amount: String, fee: String, created: UInt64) throws {
        guard sender.count == 32, recipient.count == 32, sender != recipient, !sender.allSatisfy({ $0 == 0 }),
              !recipient.allSatisfy({ $0 == 0 }), created > 0, created <= UInt64.max - Self.ttl else {
            throw Failure.invalidPayment
        }
        self.ledger = ledger
        self.sender = sender
        self.recipient = recipient
        self.created = created
        self.amount = amount
        self.fee = fee
        let source = Self.account(sender)
        let asset = Self.byteFields(ledger.definition)
        let zero = Self.le(UInt32(0))
        let holding = Self.fields([source, asset, zero])
        let transfer = try Self.fields([holding, Self.quantity(amount), Self.account(recipient)])
        let body = Self.le(UInt32(2)) + Self.field(transfer)
        let header = Self.bytes("4e5254300000a4174c78d6341f8f98fc2adae8ed67b900")
        let frame = header + Self.le(UInt64(body.count)) + Self.le(Self.crc(body)) + Data([2]) + body
        let instruction = Self.fields([Self.field(Data("iroha.transfer".utf8)), Self.le(UInt64(frame.count)) + frame])
        let executable = zero + Self.field(Self.le(UInt64(1)) + Self.field(instruction))
        let limit = try Self.fields([zero, asset, Self.quantity(fee)])
        let authority = zero + Self.field(Self.fields([Self.le(UInt64(1)) + Self.field(limit), Data([0])]))
        payload = Self.fields([
            zero + Self.field(ledger.networkID), source, Self.le(created), executable,
            Data([1]) + Self.field(Self.le(Self.ttl)), Data([0]), authority, Self.le(UInt64(0)), Data([0])
        ])
        payloadHash = try Self.digest(payload)
        transactionHash = try Self.digest(zero + Self.field(payload)).map { String(format: "%02x", $0) }.joined()
    }

    public func finalize(signature: Data, now: UInt64) throws -> Data {
        guard now >= created, now < created + Self.ttl else { throw Failure.expired }
        guard signature.count == 64,
              try Curve25519.Signing.PublicKey(rawRepresentation: sender).isValidSignature(signature, for: payloadHash)
        else { throw Failure.incorrectSignature }
        let archive = Self.field(Self.le(UInt64(64)) + Self.byteFields(signature))
        return Data([1]) + Self.fields([archive, payload, Data([0])])
    }

    public static func digest(_ value: Data) throws -> Data {
        var hash = try (value as NSData).blake2b(32)
        hash[31] |= 1
        return hash
    }

    private static func quantity(_ value: String) throws -> Data {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard value.utf8.count <= 156, (1...2).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts[0].count == 1 || parts[0].first != "0", parts.count == 1 || parts[1].count <= 9 && parts[1].last != "0",
              let n = BigUInt(parts.joined()), n > 0, n.bitWidth <= 511 else { throw Failure.invalidPayment }
        var signed = Data(n.serialize().reversed())
        if let high = signed.last, high >= 128 { signed.append(0) }
        return fields([le(UInt32(signed.count)) + signed, le(UInt32(parts.count == 2 ? parts[1].count : 0))])
    }

    private static func field(_ value: Data) -> Data {
        var n = value.count
        var length = Data()
        repeat {
            let low = UInt8(n & 127)
            n >>= 7
            length.append(n == 0 ? low : low | 128)
        } while n > 0
        return length + value
    }
    private static func fields(_ values: [Data]) -> Data { values.reduce(into: Data()) { $0.append(field($1)) } }
    private static func byteFields(_ data: Data) -> Data { Data(data.flatMap { [UInt8(1), $0] }) }
    private static func account(_ key: Data) -> Data {
        le(UInt32(0)) + field(le(UInt64(33)) + byteFields(Data([0]) + key))
    }
    private static func le<T: FixedWidthInteger>(_ value: T) -> Data {
        var little = value.littleEndian
        return withUnsafeBytes(of: &little) { Data($0) }
    }
    private static func bytes(_ literal: String) -> Data {
        Data(stride(from: 0, to: literal.count, by: 2).compactMap { UInt8(literal.dropFirst($0).prefix(2), radix: 16) })
    }
    private static func crc(_ bytes: Data) -> UInt64 {
        var value = UInt64.max
        for byte in bytes {
            value ^= UInt64(byte)
            for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 1 ? 0xC96C5795D7870F42 : 0) }
        }
        return ~value
    }
}

/// Only a settlement receipt can supply an actual fee. A signed fee_payment
/// contains limits and cannot establish what was debited or who paid it.
public struct XorFeeReceipt: Codable, Equatable, Sendable {
    private struct Fields: Codable, Equatable, Sendable {
        struct Debit: Codable, Equatable, Sendable {
            let kind: String
            let value: String
        }

        let version: UInt16
        let source_id: String
        let block_height: UInt64
        let debit_source: Debit
        let fee_asset_id: String
        let fee_amount: String
    }

    private let fields: Fields?

    public init(from decoder: Decoder) throws {
        // Unsupported sponsor variants or malformed optional fee data must
        // not hide the account movement or invalidate its whole history page.
        fields = try? Fields(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fields)
    }

    public func paid(by account: String, asset: String, height: UInt64?, hash: String?) -> String? {
        guard let fields, fields.version == 2, fields.block_height > 0, fields.block_height == height,
              fields.debit_source.kind == "account", fields.debit_source.value == account,
              fields.fee_asset_id == asset, fields.source_id.utf8.count == 64,
              fields.source_id.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
              let last = fields.source_id.utf8.last, "13579BDF".utf8.contains(last),
              NativeXorTransfer.matches(hash: fields.source_id.lowercased(), reported: hash),
              fields.fee_amount.utf8.count <= 156, !fields.fee_amount.isEmpty else { return nil }
        return fields.fee_amount
    }
}
