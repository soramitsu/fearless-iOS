import BigInt
import CryptoKit
import Foundation
import WalletCore

struct SolanaChainAccount {
    let program: String
    let bytes: Data
    let space: UInt64
    let executable: Bool

    func key(at offset: Int) -> String? {
        guard offset + 32 <= bytes.count else { return nil }
        return SolanaWire.base58(bytes.subdata(in: offset..<offset + 32))
    }
}

private typealias P = SolanaPrograms

struct SolanaSwapPlan {
    let swap: SolanaSwapInstruction
    private let messageDigest: Data
    private var created = [String: String]()
    private var wrapped = [String: UInt64]()
    private var tempFunds = [String: UInt64]()
    private var initialized = Set<String>()
    private var closed = Set<String>()
    private var sync = Set<String>()
    private var router = false

    init(transaction tx: SolanaCompiledTransaction, keys: [String], wallet: String) throws {
        messageDigest = Data(SHA256.hash(data: tx.message))
        guard tx.keys.prefix(tx.signatures.count).contains(wallet) else { throw SolanaSwapError.accounts }
        var instruction: SolanaSwapInstruction?
        for ix in tx.instructions {
            let program = keys[ix.program], a = ix.accounts.map { keys[$0] }, d = ix.data
            var r = SolanaReader(d)
            let setup = instruction == nil
            switch program {
            case P.compute:
                let op = try r.byte()
                guard a.isEmpty, (op == 2 && r.remaining == 4) || (op == 3 && r.remaining == 8) else { throw SolanaSwapError.unsupported }
            case P.associated:
                guard setup, a.count == 6, d.isEmpty || d == Data([0]) || d == Data([1]),
                      [wallet, tx.keys[0]].contains(a[0]), a[2] == wallet, a[4] == P.system, P.isToken(a[5]),
                      created.updateValue(a[3], forKey: a[1]) == nil,
                      try Self.associated(wallet, mint: a[3], token: a[5]) == a[1] else { throw SolanaSwapError.accounts }
            case P.system:
                guard setup, a.count == 2, a[0] == wallet else { throw SolanaSwapError.accounts }
                let op = try r.number(4), lamports = try r.number(8)
                if op == 0 {
                    guard try r.number(8) == 165, SolanaWire.base58(Data(try r.take(32))) == P.token,
                          tx.keys.prefix(tx.signatures.count).contains(a[1]), a[1] != wallet,
                          tempFunds.updateValue(lamports, forKey: a[1]) == nil else { throw SolanaSwapError.accounts }
                } else {
                    guard op == 2, wrapped.updateValue(lamports, forKey: a[1]) == nil else { throw SolanaSwapError.unsupported }
                }
                guard r.remaining == 0 else { throw SolanaSwapError.malformed }
            case P.token:
                switch try r.byte() {
                case 17:
                    guard r.remaining == 0, setup, a.count == 1, wrapped[a[0]] != nil, sync.insert(a[0]).inserted else { throw SolanaSwapError.accounts }
                case 18:
                    guard setup, a.count == 2, a[1] == P.wrapped, tempFunds[a[0]] != nil,
                          SolanaWire.base58(Data(try r.take(32))) == wallet, r.remaining == 0,
                          initialized.insert(a[0]).inserted else { throw SolanaSwapError.accounts }
                case 9:
                    guard r.remaining == 0, !setup, a.count == 3, a[1] == wallet, a[2] == wallet, closed.insert(a[0]).inserted else { throw SolanaSwapError.accounts }
                default: throw SolanaSwapError.unsupported
                }
            case P.ray where d.first == 5 || d.first == 6:
                guard a.count == 6, a[0] == wallet, Array(a.suffix(3)) == [P.token, P.associated, P.system],
                      a[1] == (try Self.associated(wallet, mint: P.wrapped, token: P.token)) else { throw SolanaSwapError.accounts }
                if try r.byte() == 5 {
                    guard setup, a[2] == P.wrapped, wrapped.updateValue(try r.number(8), forKey: a[1]) == nil,
                          sync.insert(a[1]).inserted else { throw SolanaSwapError.accounts }
                } else {
                    guard !setup, a[2] == wallet, closed.insert(a[1]).inserted else { throw SolanaSwapError.accounts }
                }
                guard r.remaining == 0 else { throw SolanaSwapError.malformed }
            default:
                guard instruction == nil else { throw SolanaSwapError.unsupported }
                instruction = try SolanaSwapInstruction.decode(program: program, accounts: a, data: d, wallet: wallet)
                router = program == P.ray
            }
        }
        guard let instruction, instruction.maximum > 0, instruction.minimum > 0, instruction.source != instruction.destination,
              Set(wrapped.keys) == sync, Set(tempFunds.keys) == initialized, initialized.isSubset(of: closed),
              Set(created.keys).isSubset(of: [instruction.source, instruction.destination]) else { throw SolanaSwapError.limits }
        swap = instruction
    }

    func review(wallet: String, accounts: [String: SolanaChainAccount], writable: [String], networkFee: UInt64, rent: UInt64, rent2022: UInt64) throws -> SolanaDAppReview {
        let (input, inputDecimals) = try endpoint(swap.source, mint: swap.inputMint, wallet: wallet, accounts: accounts)
        let (output, outputDecimals) = try endpoint(swap.destination, mint: swap.outputMint, wallet: wallet, accounts: accounts)
        guard input != output else { throw SolanaSwapError.accounts }
        for (key, account) in accounts where account.executable && !P.supportedExecutables.contains(key) { throw SolanaSwapError.unsupported }
        for key in writable where key != swap.source && key != swap.destination {
            if let account = accounts[key], P.isToken(account.program), account.key(at: 32) == wallet { throw SolanaSwapError.accounts }
        }
        let nativeEndpoint = input == P.wrapped ? swap.source : output == P.wrapped ? swap.destination : nil
        guard closed.allSatisfy({ $0 == nativeEndpoint }), wrapped.keys.allSatisfy({ $0 == swap.source && input == P.wrapped }),
              initialized.allSatisfy({ $0 == nativeEndpoint }) else { throw SolanaSwapError.accounts }
        let nativeFunding = wrapped[swap.source] ?? 0
        guard nativeFunding <= swap.maximum else { throw SolanaSwapError.limits }
        for (key, funds) in tempFunds {
            let amountLimit = key == swap.source ? swap.maximum - nativeFunding : 0
            guard funds >= rent, funds - rent <= amountLimit else { throw SolanaSwapError.limits }
        }
        var minimum = swap.minimum
        var feeMint: String?
        if let fee = swap.feeAccount {
            guard let account = accounts[fee], let mint = account.key(at: 0), account.bytes.count == 165, account.bytes[108] == 1,
                  account.program == accounts[mint]?.program, mint == input || mint == output else { throw SolanaSwapError.accounts }
            feeMint = mint
            if mint == output {
                // Conservative net bound for programs collecting the fee on output.
                let factor = 10_000 - UInt64(swap.feeBps)
                minimum = (minimum / 10_000) * factor + (minimum % 10_000) * factor / 10_000
                guard minimum > 0 else { throw SolanaSwapError.limits }
            }
        }
        var rentTotal: UInt64 = 0
        for (key, mint) in [(swap.source, input), (swap.destination, output)] where accounts[key] == nil {
            let required = accounts[mint]?.program == P.token2022 ? rent2022 : rent
            let (total, overflow) = rentTotal.addingReportingOverflow(required)
            guard !overflow else { throw SolanaSwapError.limits }
            rentTotal = total
        }
        return .swap(SolanaSwapReview(venue: swap.venue, inputMint: input, outputMint: output,
                                      maximumInput: Self.amount(swap.maximum, decimals: inputDecimals),
                                      minimumOutput: Self.amount(minimum, decimals: outputDecimals),
                                      networkFeeLamports: networkFee, additionalRentLamports: rentTotal,
                                      platformFeeBasisPoints: swap.feeBps, platformFeeMint: feeMint, transactionDigest: messageDigest))
    }

    private func endpoint(_ key: String, mint explicit: String?, wallet: String, accounts: [String: SolanaChainAccount]) throws -> (String, Int) {
        let state = accounts[key]
        guard let mint = explicit ?? state?.key(at: 0) ?? created[key] ?? (tempFunds[key] == nil ? nil : P.wrapped),
              let mintState = accounts[mint], P.isToken(mintState.program), mintState.space == 82,
              mintState.bytes.count == 82, mintState.bytes[45] == 1,
              created[key] == nil || created[key] == mint else { throw SolanaSwapError.accounts }
        if let state {
            guard !state.executable, state.program == mintState.program, state.bytes.count == 165, state.bytes[108] == 1,
                  state.key(at: 0) == mint, state.key(at: 32) == wallet, tempFunds[key] == nil else { throw SolanaSwapError.accounts }
        } else if tempFunds[key] != nil {
            guard mint == P.wrapped else { throw SolanaSwapError.accounts }
        } else {
            guard created[key] != nil || router, try Self.associated(wallet, mint: mint, token: mintState.program) == key else {
                throw SolanaSwapError.accounts
            }
        }
        return (mint, Int(mintState.bytes[44]))
    }

    static func amount(_ units: UInt64, decimals: Int) -> String {
        guard decimals > 0 else { return String(units) }
        let digits = String(units)
        let padded = String(repeating: "0", count: max(0, decimals + 1 - digits.count)) + digits
        let point = padded.index(padded.endIndex, offsetBy: -decimals)
        var fraction = String(padded[point...])
        while fraction.last == "0" { fraction.removeLast() }
        return String(padded[..<point]) + (fraction.isEmpty ? "" : "." + fraction)
    }

    // SPL associated token accounts are the first off-curve PDA for these seeds.
    static func associated(_ wallet: String, mint: String, token: String) throws -> String {
        guard let owner = SolanaWire.decode(wallet), let mintKey = SolanaWire.decode(mint),
              let tokenProgram = SolanaWire.decode(token), let associatedProgram = SolanaWire.decode(P.associated) else { throw SolanaSwapError.accounts }
        return try derived(seeds: owner + tokenProgram + mintKey, program: associatedProgram)
    }

    /// The first address off the curve for these seeds, which no private key can own.
    static func derived(seeds: Data, program: Data) throws -> String {
        let suffix = program + Data("ProgramDerivedAddress".utf8)
        let prime = (BigUInt(1) << 255) - 19
        let d = BigUInt("37095705934669439343138083508754565189542113879843219016388785533085940283555")
        for bump in stride(from: 255, through: 0, by: -1) {
            let digest = Data(SHA256.hash(data: seeds + Data([UInt8(bump)]) + suffix))
            var bytes = Array(digest)
            bytes[31] &= 127
            let y = BigUInt(Data(bytes.reversed())), y2 = y * y % prime
            let product = ((y2 + prime - 1) * (d * y2 + 1)) % prime
            if product.power((prime - 1) >> 1, modulus: prime) == prime - 1 { return SolanaWire.base58(digest) }
        }
        throw SolanaSwapError.accounts
    }
}
