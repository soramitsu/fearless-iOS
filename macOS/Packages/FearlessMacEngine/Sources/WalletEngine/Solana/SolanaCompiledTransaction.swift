import CryptoKit
import Foundation
import WalletCore

enum SolanaSwapError: LocalizedError, WebsiteReply {
    case malformed, unsupported, accounts, limits, stale

    var errorDescription: String? {
        switch self {
        case .malformed: "The website supplied an invalid Solana transaction."
        case .unsupported: "This transaction contains an instruction Fearless cannot review."
        case .accounts: "The swap accounts could not be verified against this Solana wallet."
        case .limits: "The swap amount or fee could not be verified."
        case .stale: "This transaction or its review expired. Request a new quote."
        }
    }
}

struct SolanaReader {
    let bytes: [UInt8]
    var offset = 0
    init(_ data: Data) { bytes = Array(data) }
    var remaining: Int { bytes.count - offset }
    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining else { throw SolanaSwapError.malformed }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }
    mutating func byte() throws -> UInt8 {
        guard offset < bytes.count else { throw SolanaSwapError.malformed }
        defer { offset += 1 }
        return bytes[offset]
    }
    mutating func number(_ length: Int) throws -> UInt64 {
        try take(length).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }
    mutating func shortVec() throws -> Int {
        var result = 0
        for shift in [0, 7, 14] {
            let next = try byte()
            guard (shift == 0 || next != 0), (shift != 14 || next <= 3) else { throw SolanaSwapError.malformed }
            result |= Int(next & 0x7f) << shift
            if next < 128 { return result }
        }
        throw SolanaSwapError.malformed
    }
}

struct SolanaCompiledTransaction {
    struct Instruction {
        let program: Int
        let accounts: [Int]
        let data: Data
    }
    struct Lookup {
        let table: String
        let writable: [Int]
        let readonly: [Int]
    }
    let wire: Data
    let message: Data
    let signatures: [Data]
    let keys: [String]
    let lookups: [Lookup]
    let blockhash: String
    let instructions: [Instruction]
    let readonlySigned: Int
    let readonlyUnsigned: Int

    init(base64: String) throws {
        guard base64.utf8.count <= 1644, let wire = Data(base64Encoded: base64), wire.count <= 1232 else { throw SolanaSwapError.malformed }
        self.wire = wire
        var reader = SolanaReader(wire)
        let count = try reader.shortVec()
        guard (1...12).contains(count) else { throw SolanaSwapError.malformed }
        signatures = try (0..<count).map { _ in Data(try reader.take(64)) }
        message = Data(wire.dropFirst(reader.offset))
        let first = try reader.byte()
        let versioned = first == 128
        let required = try versioned ? reader.byte() : first
        readonlySigned = Int(try reader.byte())
        readonlyUnsigned = Int(try reader.byte())
        let staticCount = try reader.shortVec()
        guard required == count, readonlySigned < count, staticCount <= 256,
              count + readonlyUnsigned <= staticCount else { throw SolanaSwapError.malformed }
        keys = try (0..<staticCount).map { _ in SolanaWire.base58(Data(try reader.take(32))) }
        blockhash = SolanaWire.base58(Data(try reader.take(32)))
        let instructionCount = try reader.shortVec()
        guard instructionCount <= reader.remaining / 3 else { throw SolanaSwapError.malformed }
        instructions = try (0..<instructionCount).map { _ in
            let program = Int(try reader.byte())
            let accounts = try reader.take(reader.shortVec()).map(Int.init)
            let bytes = try reader.take(reader.shortVec())
            // The runtime requires a static program id for each top-level instruction.
            guard program > 0, program < staticCount else { throw SolanaSwapError.malformed }
            return Instruction(program: program, accounts: accounts, data: Data(bytes))
        }
        let tables = try versioned ? reader.shortVec() : 0
        guard tables <= reader.remaining / 34 else { throw SolanaSwapError.malformed }
        lookups = try (0..<tables).map { _ in
            let key = SolanaWire.base58(Data(try reader.take(32)))
            let writable = try reader.take(reader.shortVec()).map(Int.init)
            let readonly = try reader.take(reader.shortVec()).map(Int.init)
            guard !writable.isEmpty || !readonly.isEmpty else { throw SolanaSwapError.malformed }
            return Lookup(table: key, writable: writable, readonly: readonly)
        }
        let totalKeys = staticCount + lookups.reduce(0) { $0 + $1.writable.count + $1.readonly.count }
        guard reader.remaining == 0, totalKeys <= 256, Set(keys).count == keys.count,
              instructions.allSatisfy({ $0.accounts.allSatisfy { $0 < totalKeys } }) else { throw SolanaSwapError.malformed }
        for (i, sig) in signatures.enumerated() where sig.contains(where: { $0 != 0 }) {
            guard let raw = SolanaWire.decode(keys[i]),
                  try Curve25519.Signing.PublicKey(rawRepresentation: raw).isValidSignature(sig, for: message) else {
                throw SolanaSwapError.malformed
            }
        }
    }

    func signed(with signature: Data, by address: String) throws -> Data {
        guard let slot = keys.prefix(signatures.count).firstIndex(of: address), signature.count == 64,
              let raw = SolanaWire.decode(address),
              try Curve25519.Signing.PublicKey(rawRepresentation: raw).isValidSignature(signature, for: message) else { throw SolanaSwapError.accounts }
        var signed = wire
        signed.replaceSubrange((1 + slot * 64)..<(1 + (slot + 1) * 64), with: signature)
        return signed
    }

    func resolved(_ tables: [String: [String]]) throws -> [String] {
        var writable: [String] = [], readonly: [String] = []
        for lookup in lookups {
            guard let entries = tables[lookup.table],
                  (lookup.writable + lookup.readonly).allSatisfy({ entries.indices.contains($0) }) else { throw SolanaSwapError.accounts }
            writable.append(contentsOf: lookup.writable.map { entries[$0] })
            readonly.append(contentsOf: lookup.readonly.map { entries[$0] })
        }
        let all = keys + writable + readonly
        guard Set(all).count == all.count else { throw SolanaSwapError.accounts }
        return all
    }

    func writableKeys(_ all: [String]) -> [String] {
        let extra = lookups.reduce(0) { $0 + $1.writable.count }
        return Array(keys.prefix(signatures.count - readonlySigned)) +
            Array(keys[signatures.count..<(keys.count - readonlyUnsigned)]) +
            Array(all.dropFirst(keys.count).prefix(extra))
    }
}
