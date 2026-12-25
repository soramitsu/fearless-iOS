import Foundation

// Shared by the iOS app, `SSFUtils` and `WalletCore` through symbolic links, so that every place that writes, reads or
// signs for an Iroha account uses one definition of the ledgers and of their account IDs.

/// The data model of a ledger decides an account ID's bytes and the shape of a signed transaction.
enum IrohaDataModel: Int, CaseIterable, Sendable {
    /// An account ID holds the public key.
    case keyed = 4
    /// An account ID commits to the public key, which a transaction states next to its signature.
    case committed = 5
}

/// The ledgers this wallet pins. A payment is signed only for this genesis and only while the node reports this data
/// model. Change both together after a ledger restarts or migrates.
enum IrohaPinnedLedger: CaseIterable, Sendable {
    /// The Taira ledger that started on 22 October 2026 and answers at taira.sora.org. The ledger that a reset founded on
    /// 22 December 2026, on data model 5, has its own names under sorafs.taira.sora.org, and this wallet does not use it.
    case taira
    /// SORA Nexus. Its migration to `committed` is planned (hyperledger-iroha specs/account_id_commitment.md, 9.3).
    case minamoto

    var genesis: String {
        switch self {
        case .taira: return "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774"
        case .minamoto: return "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"
        }
    }

    /// Names the balances this ledger holds: the genesis they started from. A migration that carries the balances into a
    /// new genesis keeps this name, so that a payment left open before it still holds a second one. A ledger that starts
    /// with new balances, as Taira does after a reset, takes its own genesis.
    var balancesOrigin: String { genesis }

    /// Neither ledger has moved to `committed` yet.
    var dataModel: IrohaDataModel { .keyed }
    var prefix: Int { self == .taira ? 369 : 753 }

    static func ledger(prefix: Int) -> Self? { allCases.first { $0.prefix == prefix } }
}

/// Account IDs of data model 5: `header · curve · BLAKE2b-384(preimage)`.
enum IrohaAccountID {
    static let byteCount = 50
    static let singleHeader: UInt8 = 0x04
    private static let digestLength = 48
    private static let personalization = Data("iroha:acct:id:v1".utf8)

    static func digest(_ preimage: Data) -> Data {
        IrohaBlake2b.hash(preimage, length: digestLength, personalization: personalization)
    }

    /// The ID of the account that data model 4 names `header · tag · curve · length · key`. The preimage is those
    /// bytes with the new header, so an old address has one new ID and no old address can be read from a new one.
    static func single(keyed: Data) -> Data {
        let body = keyed.dropFirst()
        let curve = body.dropFirst().first ?? 0
        return Data([singleHeader, curve]) + digest(Data([singleHeader]) + body)
    }

    static func ed25519(_ publicKey: Data) -> Data {
        single(keyed: Data([0x02, 0x00, 0x01, 0x20]) + publicKey)
    }
}

/// Unkeyed BLAKE2b (RFC 7693) with an optional personalization, which CryptoKit and the linked C library lack.
enum IrohaBlake2b {
    private static let blockSize = 128
    private static let initial: [UInt64] = [
        0x6A09_E667_F3BC_C908, 0xBB67_AE85_84CA_A73B, 0x3C6E_F372_FE94_F82B, 0xA54F_F53A_5F1D_36F1,
        0x510E_527F_ADE6_82D1, 0x9B05_688C_2B3E_6C1F, 0x1F83_D9AB_FB41_BD6B, 0x5BE0_CD19_137E_2179
    ]
    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]

    /// `length` is 1...64 bytes and `personalization` is empty or 16 bytes.
    static func hash(_ message: Data, length: Int, personalization: Data = Data()) -> Data {
        precondition((1 ... 64).contains(length) && [0, 16].contains(personalization.count))
        var state = initial
        state[0] ^= 0x0101_0000 ^ UInt64(length)
        for (index, byte) in personalization.enumerated() {
            state[6 + index / 8] ^= UInt64(byte) << UInt64(8 * (index % 8))
        }

        let bytes = [UInt8](message)
        var offset = 0
        // The last block is compressed on its own, also when it is full or when the message is empty.
        while bytes.count - offset > blockSize {
            compress(&state, words(bytes, at: offset), count: UInt64(offset + blockSize), isLast: false)
            offset += blockSize
        }
        compress(&state, words(bytes, at: offset), count: UInt64(bytes.count), isLast: true)
        return Data(state.flatMap { word in (0 ..< 8).map { UInt8(truncatingIfNeeded: word >> UInt64(8 * $0)) } }.prefix(length))
    }

    private static func words(_ bytes: [UInt8], at offset: Int) -> [UInt64] {
        var words = [UInt64](repeating: 0, count: 16)
        for index in 0 ..< min(blockSize, bytes.count - offset) {
            words[index / 8] |= UInt64(bytes[offset + index]) << UInt64(8 * (index % 8))
        }
        return words
    }

    private static func compress(_ state: inout [UInt64], _ message: [UInt64], count: UInt64, isLast: Bool) {
        var v = state + initial
        v[12] ^= count
        if isLast { v[14] = ~v[14] }

        func rotate(_ value: UInt64, _ bits: UInt64) -> UInt64 { (value >> bits) | (value << (64 - bits)) }
        func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
            v[a] = v[a] &+ v[b] &+ x
            v[d] = rotate(v[d] ^ v[a], 32)
            v[c] = v[c] &+ v[d]
            v[b] = rotate(v[b] ^ v[c], 24)
            v[a] = v[a] &+ v[b] &+ y
            v[d] = rotate(v[d] ^ v[a], 16)
            v[c] = v[c] &+ v[d]
            v[b] = rotate(v[b] ^ v[c], 63)
        }

        for round in 0 ..< 12 {
            let order = sigma[round % 10]
            mix(0, 4, 8, 12, message[order[0]], message[order[1]])
            mix(1, 5, 9, 13, message[order[2]], message[order[3]])
            mix(2, 6, 10, 14, message[order[4]], message[order[5]])
            mix(3, 7, 11, 15, message[order[6]], message[order[7]])
            mix(0, 5, 10, 15, message[order[8]], message[order[9]])
            mix(1, 6, 11, 12, message[order[10]], message[order[11]])
            mix(2, 7, 8, 13, message[order[12]], message[order[13]])
            mix(3, 4, 9, 14, message[order[14]], message[order[15]])
        }
        for index in state.indices { state[index] ^= v[index] ^ v[index + 8] }
    }
}
