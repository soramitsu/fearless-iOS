import Foundation

/// Pinned public ledger identities and settlement checks. Signing remains unavailable.
public enum NativeXorTransfer {
    public enum Ledger: String, CaseIterable, Sendable {
        case taira, minamoto

        public var genesis: String {
            switch self {
            case .taira: return "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774"
            case .minamoto: return "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"
            }
        }
        public var prefix: Int { self == .taira ? 369 : 753 }
        public var origin: String { self == .taira ? "https://taira.sora.org" : "https://minamoto.sora.org" }
        public var xor: String { self == .taira ? "6TEAJqbb8oEPmLncoNiMRbLEK6tw" : "6QkzMtaz7jvBUWnMcuqmR59X4JU2" }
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
