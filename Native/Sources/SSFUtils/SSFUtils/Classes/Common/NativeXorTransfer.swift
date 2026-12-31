import BigInt
import CryptoKit
import Foundation
import IrohaCrypto

/// One global, non-sponsored XOR payment. No arbitrary instruction, nonce, metadata or custom fee currency.
public struct NativeXorTransfer: Sendable {
    public enum Ledger: String, CaseIterable, Sendable {
        case taira, minamoto

        private var pinned: IrohaPinnedLedger { self == .taira ? .taira : .minamoto }
        public var genesis: String { pinned.genesis }
        public var balancesOrigin: String { pinned.balancesOrigin }
        public var networkID: Data { NativeXorTransfer.bytes(String(genesis.dropFirst(5).prefix(64))) }
        public var prefix: Int { pinned.prefix }
        /// An account ID of data model 5 does not hold its key. The first transaction the account signs writes it.
        public var recordsKeys: Bool { dataModel == .committed }
        var dataModel: IrohaDataModel { pinned.dataModel }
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

    /// What one payment costs on both reviewed deployments: 0.001 for its instruction and 0.00005 for each unit of gas.
    /// Never sign under changed pricing or an unrecognized transaction schema.
    public enum Fee: Sendable {
        /// 180 gas for the transfer.
        case transfer
        /// The transfer, and 143 gas for writing the account's key to the ledger: 64, and one for each of the 79 bytes of
        /// an Ed25519 controller. The node refuses a lower limit before it writes the key.
        case transferAndKey

        public var limit: String { self == .transfer ? "0.01" : "0.01715" }
        public var units: UInt64 { self == .transfer ? 10_000_000 : 17_150_000 }
    }

    /// What `GET /v1/accounts/{id}` tells about an account's key.
    public struct Account: Decodable {
        struct Controller: Decodable { let status: String }
        let controller: Controller?
    }

    /// `account` is nil when the ledger does not know it. A key is never removed, so the fee cannot rise after this read.
    public static func fee(ledger: Ledger, account: Account?) -> Fee {
        ledger.recordsKeys && account?.controller?.status != "recorded" ? .transferAndKey : .transfer
    }

    /// The node must report the data model pinned with the ledger's genesis: it decides the account IDs and the shape of
    /// the transaction, so a payment is never signed in one ledger's format for another. Both reviewed deployments
    /// report the same schema hash.
    public static func verify(ledger: Ledger, capabilities: Capabilities) throws {
        try verifyReads(ledger: ledger, capabilities: capabilities)
        guard capabilities.signed_transaction_schema_hash_hex == "7ab5ff9c572efb316deac478f19209c5" else {
            throw Failure.unsupportedDeployment
        }
    }

    /// A read sends only an address, and the data model alone decides how that is written. A new transaction schema stops
    /// payments, not balances and history.
    public static func verifyReads(ledger: Ledger, capabilities: Capabilities) throws {
        guard capabilities.data_model_version == ledger.dataModel.rawValue else { throw Failure.unsupportedDeployment }
    }

    public static func verify(ledger: Ledger, parameters: Parameters) throws {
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
    /// The Ed25519 key that signs.
    public let sender: Data
    /// The account ID that is paid, in the bytes its address holds.
    public let recipient: Data
    public let amount: String
    public let fee: String
    public let created: UInt64
    public let payloadHash: Data
    public let transactionHash: String
    public static let ttl: UInt64 = 60_000

    /// `sender` is the signing key and `recipient` the account ID in the recipient's address. Only an Ed25519 account
    /// in the ledger's own format is paid: an ID of the other data model is refused, never converted.
    public init(ledger: Ledger, sender: Data, recipient: Data, amount: String, fee: String, created: UInt64) throws {
        guard sender.count == 32, !sender.allSatisfy({ $0 == 0 }), created > 0, created <= UInt64.max - Self.ttl else {
            throw Failure.invalidPayment
        }
        let source = Self.accountField(Self.accountID(of: sender, on: ledger))
        guard Self.isPayable(recipient, on: ledger), Self.accountField(recipient) != source else { throw Failure.invalidPayment }
        self.ledger = ledger
        self.sender = sender
        self.recipient = recipient
        self.created = created
        self.amount = amount
        self.fee = fee
        let asset = Self.byteFields(ledger.definition)
        let zero = Self.le(UInt32(0))
        let holding = Self.fields([source, asset, zero])
        let transfer = try Self.fields([holding, Self.quantity(amount), Self.accountField(recipient)])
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
        var transaction = [archive, payload, Data([0])]
        // An account ID of data model 5 is a digest of the key, so the transaction states the key next to the signature.
        // The field is outside the signed payload and its hash.
        if ledger.dataModel == .committed { transaction.append(Self.authorityWitness(sender)) }
        return Data([1]) + Self.fields(transaction)
    }

    /// `Single(PublicKey)`. The key is Ed25519: wire algorithm 0.
    private static func authorityWitness(_ key: Data) -> Data {
        let ed25519 = le(UInt32(0))
        return le(UInt32(0)) + field(ed25519) + field(le(UInt64(key.count)) + key)
    }

    /// The account ID of an Ed25519 key on a ledger.
    public static func accountID(of publicKey: Data, on ledger: Ledger) -> Data {
        ledger.dataModel == .committed ? IrohaAccountID.ed25519(publicKey) : keyedAccountPrefix + publicKey
    }

    private static let keyedAccountPrefix = Data([0x02, 0x00, 0x01, 0x20])

    private static func isPayable(_ account: Data, on ledger: Ledger) -> Bool {
        switch ledger.dataModel {
        case .keyed:
            return account.count == 36 && account.prefix(4) == keyedAccountPrefix && !account.dropFirst(4).allSatisfy { $0 == 0 }
        case .committed:
            return account.count == IrohaAccountID.byteCount && account.prefix(2) == Data([IrohaAccountID.singleHeader, 0x01])
        }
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
    /// Data model 4 writes a controller with the key, data model 5 the account ID itself.
    private static func accountField(_ account: Data) -> Data {
        if account.count == IrohaAccountID.byteCount { return le(UInt64(account.count)) + account }
        return le(UInt32(0)) + field(le(UInt64(33)) + byteFields(Data([0]) + account.dropFirst(keyedAccountPrefix.count)))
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

/// A signed fee payment sets limits. Only a matching settlement receipt identifies the payer and actual debit.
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
