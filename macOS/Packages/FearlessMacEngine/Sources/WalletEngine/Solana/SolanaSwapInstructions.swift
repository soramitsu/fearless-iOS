import CryptoKit
import Foundation

enum SolanaPrograms {
    static let system = "11111111111111111111111111111111"
    static let token = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
    static let token2022 = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"
    static let associated = "ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL"
    static let wrapped = "So11111111111111111111111111111111111111112"
    static let compute = "ComputeBudget111111111111111111111111111111"
    static let memo = "MemoSq4gqABAXKb96qnH8TysNcWxMyWCqXgDLGmfcHr"
    static let jupiter = "JUP6LkbZbjS1jKKwapdHNy74zcZ3tLUZoi5QNyVTaV4"
    static let ray = "routeUGWgWzqBWFcrCfv8tritsqukccJPu3q5GPP3xS"
    static let orca = "whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc"
    static let clmm = "CAMMCzo5YL8w4VFF8KVHrK22GGUsp5VTaW7grrKgrWqK"
    static let cpmm = "CPMMoo8L3F4NbTegBCKVNunggL7H1ZpdTHKxQB5qKP1C"
    static let amm = "675kPX9MHTjS2zt1qfr1NYHuzeLXfQM9H24wFSUt1Mp8"
    static let bison = "BiSoNHVpsVZW2F7rx2eQ59yQwKxzU5NvBcmKshCSUypi"
    static let zeroFi = "ZERor4xhbUycZ6gb9ntrhqscUcZmAbQDjEAtCf4hbZY"
    static let humidiFi = "9H6tua7jkLhdm3w8BvgpTn5LZNU7g4ZynDmCiNN3q6Rp"
    static let tessera = "TessVdML9pBGgG9yGks7o4HewRaXVAMuoVj4x83GLQH"
    static let deriverse = "DRVSpZ2YUYYKgZP8XtLhAGtT1zYSCKzeHfb4DgRnrgqD"
    static let poolPrograms = [clmm, cpmm, amm]
    static let supportedExecutables: Set<String> = [system, token, token2022, associated, compute, memo, jupiter, ray, orca, clmm, cpmm, amm, bison, zeroFi, humidiFi, tessera, deriverse]
    static func isToken(_ key: String) -> Bool { key == token || key == token2022 }
}

private typealias P = SolanaPrograms

struct SolanaSwapInstruction {
    let venue: String
    let source: String
    let destination: String
    let inputMint: String?
    let outputMint: String?
    let maximum: UInt64
    let minimum: UInt64

    private(set) var feeBps: UInt16 = 0
    private(set) var feeAccount: String?

    static func discriminator(_ name: String) -> Data {
        Data(SHA256.hash(data: Data(("global:" + name).utf8)).prefix(8))
    }

    static func decode(program: String, accounts a: [String], data: Data, wallet: String) throws -> Self {
        var r = SolanaReader(data)
        if program == P.ray {
            let op = try r.byte()
            guard op == 0, a.count >= 12, Array(a.prefix(5)) == [P.token, P.token2022, P.associated, P.system, wallet],
                  P.poolPrograms.contains(a[7]), a[8] == a[6] else { throw SolanaSwapError.unsupported }
            // The router infers additional hops from subsequent executable accounts.
            // Bind the account boundary of this hop before applying its amount fields.
            switch a[7] {
            case P.cpmm: guard a.count == 17 else { throw SolanaSwapError.unsupported }
            case P.amm: guard a.count == 24 else { throw SolanaSwapError.unsupported }
            default:
                guard a.count >= 18, a[16] == P.memo,
                      a.dropFirst(17).allSatisfy({ !P.supportedExecutables.contains($0) }) else { throw SolanaSwapError.unsupported }
            }
            let maximum = try r.number(8), minimum = try r.number(8)
            guard r.remaining == 0 || (a[7] == P.clmm && r.remaining == 16) else { throw SolanaSwapError.unsupported }
            return Self(venue: "Raydium", source: a[5], destination: a[6], inputMint: a[9], outputMint: a[10], maximum: maximum, minimum: minimum)
        }

        if program == P.amm {
            // Raydium AMM v4's orderbook-free SwapBaseInV2 and SwapBaseOutV2.
            let op = try r.byte()
            guard op == 16 || op == 17, a.count == 8, a[0] == P.token, a[7] == wallet else { throw SolanaSwapError.unsupported }
            let maximum = try r.number(8), minimum = try r.number(8)
            guard r.remaining == 0 else { throw SolanaSwapError.malformed }
            return Self(venue: "Raydium", source: a[5], destination: a[6], inputMint: nil, outputMint: nil,
                        maximum: maximum, minimum: minimum)
        }

        let id = Data(try r.take(8))
        if program == P.jupiter { return try jupiter(id, &r, a, wallet) }
        if program == P.cpmm, id == discriminator("swap_base_input") || id == discriminator("swap_base_output") {
            guard a.count == 13, a[0] == wallet, P.isToken(a[8]), P.isToken(a[9]) else { throw SolanaSwapError.accounts }
            let maximum = try r.number(8), minimum = try r.number(8)
            guard r.remaining == 0 else { throw SolanaSwapError.malformed }
            return Self(venue: "Raydium", source: a[4], destination: a[5], inputMint: a[10], outputMint: a[11], maximum: maximum, minimum: minimum)
        }
        let v2 = id == discriminator("swap_v2")
        guard id == discriminator("swap") || v2 else { throw SolanaSwapError.unsupported }
        let amount = try r.number(8), threshold = try r.number(8)
        let priceLimit = try r.take(16)
        let exactIn = try r.byte()
        guard exactIn <= 1, exactIn == 1 || priceLimit.allSatisfy({ $0 == 0 }) else { throw SolanaSwapError.unsupported }
        let maximum = exactIn == 1 ? amount : threshold
        let minimum = exactIn == 1 ? threshold : amount
        if program == P.clmm {
            guard a.count >= (v2 ? 14 : 10), a[0] == wallet, r.remaining == 0 else { throw SolanaSwapError.accounts }
            return Self(venue: "Raydium", source: a[3], destination: a[4], inputMint: v2 ? a[11] : nil,
                        outputMint: v2 ? a[12] : nil, maximum: maximum, minimum: minimum)
        }
        guard program == P.orca, a.count >= (v2 ? 15 : 11), a[v2 ? 3 : 1] == wallet else { throw SolanaSwapError.unsupported }
        let direction = try r.byte()
        guard direction <= 1 else { throw SolanaSwapError.malformed }
        if v2 {
            // Only supplemental tick arrays are needed for ordinary Whirlpool swaps.
            switch try r.byte() {
            case 0: break
            case 1:
                guard try r.number(4) == 1, try r.byte() == 6, Int(try r.byte()) == a.count - 15 else { throw SolanaSwapError.unsupported }
            default: throw SolanaSwapError.malformed
            }
        }
        guard r.remaining == 0 else { throw SolanaSwapError.malformed }
        let (ai, bi) = v2 ? (7, 9) : (3, 5)
        return Self(venue: "Orca", source: a[direction == 1 ? ai : bi], destination: a[direction == 1 ? bi : ai],
                    inputMint: v2 ? a[direction == 1 ? 5 : 6] : nil, outputMint: v2 ? a[direction == 1 ? 6 : 5] : nil,
                    maximum: maximum, minimum: minimum)
    }

    private static func jupiter(_ id: Data, _ r: inout SolanaReader, _ a: [String], _ wallet: String) throws -> Self {
        let shared = id == discriminator("shared_accounts_route") || id == discriminator("shared_accounts_route_v2")
        let v2 = id == discriminator("route_v2") || id == discriminator("shared_accounts_route_v2")
        guard shared || v2 || id == discriminator("route") else { throw SolanaSwapError.unsupported }
        let source: String, destination: String, inputMint: String?, outputMint: String
        if shared {
            let offset = v2 ? 0 : 1
            guard a.count > offset + 11, a[offset + 1] == wallet else { throw SolanaSwapError.accounts }
            source = a[offset + 2]; destination = a[offset + 5]
            inputMint = a[offset + 6]; outputMint = a[offset + 7]
            _ = try r.byte() // shared authority id
        } else if v2 {
            guard a.count >= 10, a[0] == wallet, [P.jupiter, a[2]].contains(a[7]), a[9] == P.jupiter else { throw SolanaSwapError.accounts }
            source = a[1]; destination = a[2]; inputMint = a[3]; outputMint = a[4]
        } else {
            guard a.count >= 9, a[1] == wallet, [P.jupiter, a[3]].contains(a[4]), a[8] == P.jupiter else { throw SolanaSwapError.accounts }
            source = a[2]; destination = a[3]; inputMint = nil; outputMint = a[5]
        }
        if !v2 { try readRoute(&r, v2: false, accounts: a) }
        let maximum = try r.number(8), quote = try r.number(8), bps = try r.number(2)
        let platformFee = try r.number(v2 ? 2 : 1)
        guard bps < 10_000, platformFee < 10_000 else { throw SolanaSwapError.unsupported }
        if v2 {
            guard try r.number(2) == 0 else { throw SolanaSwapError.unsupported }
            try readRoute(&r, v2: true, accounts: a)
        }
        guard r.remaining == 0 else { throw SolanaSwapError.malformed }
        let factor = 10_000 - bps
        // Jupiter uses checked ceiling division for its on-chain minimum.
        let minimum = (quote / 10_000) * factor + ((quote % 10_000) * factor + 9_999) / 10_000
        var swap = Self(venue: "Jupiter", source: source, destination: destination, inputMint: inputMint,
                    outputMint: outputMint, maximum: maximum, minimum: minimum)
        if platformFee > 0 {
            let index = v2 ? (shared ? 12 : 10) : (shared ? 9 : 6)
            guard a.indices.contains(index), a[index] != source, a[index] != destination else { throw SolanaSwapError.accounts }
            swap.feeBps = UInt16(platformFee)
            swap.feeAccount = a[index]
        }
        return swap
    }

    // Consume each Borsh enum and its fields before reading the v1 amount suffix.
    // An Anchor program may ignore trailing instruction bytes.
    private static func readRoute(_ r: inout SolanaReader, v2: Bool, accounts: [String]) throws {
        let count = try r.number(4), fullWeight = v2 ? 10_000 : 100
        guard (1...16).contains(count) else { throw SolanaSwapError.unsupported }
        var available: Set<UInt8> = [0]
        var weights = [UInt8: Int]()
        var consumed = Set<UInt8>()
        for _ in 0..<count {
            let variant = try r.byte()
            let pool: String
            switch variant {
            case 7: pool = P.amm
            case 26, 40: pool = P.clmm
            case 46: pool = P.cpmm
            case 67, 195: pool = P.zeroFi
            case 17, 47:
                pool = P.orca
                guard try r.byte() <= 1 else { throw SolanaSwapError.malformed }
                if variant == 47, try r.byte() != 0 { throw SolanaSwapError.unsupported }
            case 117, 141, 177, 203, 205:
                pool = P.bison
                guard try r.byte() <= 1 else { throw SolanaSwapError.malformed }
            case 87, 118:
                pool = P.humidiFi
                _ = try r.take(8)
                guard try r.byte() <= 1 else { throw SolanaSwapError.malformed }
            case 89, 178, 208:
                pool = P.tessera
                guard try r.byte() <= 1 else { throw SolanaSwapError.malformed }
            case 161:
                pool = P.deriverse
                guard try r.byte() <= 1 else { throw SolanaSwapError.malformed }
                _ = try r.take(4)
            default: throw SolanaSwapError.unsupported
            }
            let weight = Int(try r.number(v2 ? 2 : 1)), input = try r.byte(), output = try r.byte()
            guard accounts.contains(pool), weight > 0, weight <= fullWeight, available.contains(input), input < output,
                  !consumed.contains(output) else { throw SolanaSwapError.unsupported }
            consumed.insert(input)
            available.insert(output)
            weights[input, default: 0] += weight
        }
        // Jupiter checks slippage on the final output. No path may strand a user's
        // funds in a second terminal account or consume a partially funded intermediate.
        guard available.subtracting(consumed).count == 1, weights.values.allSatisfy({ $0 == fullWeight }) else {
            throw SolanaSwapError.unsupported
        }
    }
}
