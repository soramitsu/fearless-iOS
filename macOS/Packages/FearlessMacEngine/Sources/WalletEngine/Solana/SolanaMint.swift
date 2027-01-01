import BigInt
import Foundation

/// The tag-length-value records that Token-2022 keeps after the 165 bytes both token programs share.
struct SolanaExtensions {
    enum Kind: UInt16, CaseIterable {
        case transferFeeConfig = 1, transferFeeAmount, mintCloseAuthority, confidentialTransferMint, confidentialTransferAccount
        case defaultAccountState, immutableOwner, memoTransfer, nonTransferable, interestBearingConfig, cpiGuard, permanentDelegate
        case nonTransferableAccount, transferHook, transferHookAccount, confidentialTransferFeeConfig, confidentialTransferFeeAmount
        case metadataPointer, tokenMetadata, groupPointer, tokenGroup, groupMemberPointer, tokenGroupMember
        case confidentialMintBurn, scaledUiAmountConfig, pausableConfig, pausableAccount
    }

    static let base = 165
    let records: [(tag: UInt16, value: Data)]
    /// False when the bytes end inside a record.
    let isWhole: Bool

    /// `account` is 1 for a mint and 2 for a token account, as the program writes it.
    init?(_ bytes: Data, account: UInt8) {
        var records: [(UInt16, Data)] = []
        var whole = true
        if bytes.count > Self.base {
            guard bytes[Self.base] == account else { return nil }
            var offset = Self.base + 1
            while offset + 4 <= bytes.count {
                let tag = UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
                if tag == 0 { break }
                let end = offset + 4 + Int(UInt16(bytes[offset + 2]) | UInt16(bytes[offset + 3]) << 8)
                guard end <= bytes.count else { whole = false; break }
                guard !records.contains(where: { $0.0 == tag }) else { return nil }
                records.append((tag, bytes.subdata(in: offset + 4..<end)))
                offset = end
            }
        }
        self.records = records
        isWhole = whole
    }

    subscript(_ kind: Kind) -> Data? { records.first { $0.tag == kind.rawValue }?.value }
}

private extension Data {
    func number(_ offset: Int, _ count: Int) -> UInt64 {
        self[startIndex + offset..<startIndex + offset + count].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    func double(_ offset: Int) -> Double { Double(bitPattern: number(offset, 8)) }
}

/// Why a token cannot be sent, in words for the person who holds it.
struct TransferRefusal: Error, Equatable {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// A mint account of either token program.
struct SolanaMint {
    struct Fee: Equatable {
        let basisPoints: UInt16
        let maximum: UInt64

        /// What the program withholds from the recipient, rounded up as it does.
        func withheld(from units: UInt64) -> UInt64 {
            guard basisPoints > 0, units > 0 else { return 0 }
            let exact = (BigUInt(units) * BigUInt(basisPoints) + 9999) / 10000
            return min(maximum, UInt64(clamping: exact))
        }
    }

    /// Enough for every known extension and ordinary metadata.
    static let readLength = 4096
    let program: String
    let decimals: UInt8
    let supply: UInt64
    private let isWhole: Bool
    private let extensions: SolanaExtensions

    init?(_ row: SolanaChainAccount) {
        guard !row.executable, SolanaPrograms.isToken(row.program), row.bytes.count >= 82, row.bytes[45] == 1,
              row.program == SolanaPrograms.token2022 ? row.space == 82 || row.space > 165 : row.space == 82,
              let extensions = SolanaExtensions(row.bytes, account: 1) else { return nil }
        program = row.program
        decimals = row.bytes[44]
        supply = row.bytes.number(36, 8)
        isWhole = row.space == UInt64(row.bytes.count) && extensions.isWhole
        self.extensions = extensions
    }

    /// One piece that cannot be divided is a collectible, not a token with an amount.
    var isCollectible: Bool { decimals == 0 && supply == 1 }

    /// The name and symbol stored on the mint itself.
    var label: (name: String, symbol: String)? {
        guard let value = extensions[.tokenMetadata], value.count > 72 else { return nil }
        var offset = 64
        func text() -> String? {
            guard offset + 4 <= value.count else { return nil }
            let end = offset + 4 + Int(value.number(offset, 4))
            guard end <= value.count else { return nil }
            defer { offset = end }
            return String(data: value.subdata(in: offset + 4..<end), encoding: .utf8)
        }
        guard let name = text(), let symbol = text() else { return nil }
        return (name, symbol)
    }

    /// The program shows the amounts of some tokens multiplied: by a factor their
    /// issuer sets, or by interest that grows with time.
    func displayFactor(at date: Date) -> Double {
        let now = Int64(date.timeIntervalSince1970)
        if let value = extensions[.scaledUiAmountConfig], value.count == 56 {
            let factor = now >= Int64(bitPattern: value.number(40, 8)) ? value.double(48) : value.double(32)
            return factor.isFinite && factor > 0 ? factor : 1
        }
        if let value = extensions[.interestBearingConfig], value.count == 52 {
            let start = Int64(bitPattern: value.number(32, 8)), changed = Int64(bitPattern: value.number(42, 8))
            let before = Int16(bitPattern: UInt16(value.number(40, 2))), rate = Int16(bitPattern: UInt16(value.number(50, 2)))
            let year = 31_556_736.0 * 10000
            let factor = exp(Double(before) * Double(changed - start) / year) * exp(Double(rate) * Double(now - changed) / year)
            return factor.isFinite && factor > 0 ? factor : 1
        }
        return 1
    }

    /// The size the associated token program gives a new account of this mint.
    var accountSize: Int {
        guard program == SolanaPrograms.token2022 else { return 165 }
        return 170 + (extensions[.transferFeeConfig] == nil ? 0 : 12) + (extensions[.transferHook] == nil ? 0 : 5) +
            (extensions[.pausableConfig] == nil ? 0 : 4)
    }

    /// New accounts of the mint cannot receive until the issuer thaws them.
    var opensFrozen: Bool {
        guard let state = extensions[.defaultAccountState] else { return false }
        return state != Data([1])
    }

    /// The transfer fee in force in `epoch`; nil when the token charges none.
    func fee(in epoch: UInt64) -> Fee? {
        fees.map { epoch >= $0.newerEpoch ? $0.newer : $0.older }.flatMap { $0.basisPoints > 0 && $0.maximum > 0 ? $0 : nil }
    }

    /// Whether the token charges a fee now or has set one for a later epoch.
    var chargesFee: Bool { fees.map { [$0.older, $0.newer].contains { $0.basisPoints > 0 && $0.maximum > 0 } } ?? false }

    private var fees: (older: Fee, newer: Fee, newerEpoch: UInt64)? {
        guard let value = extensions[.transferFeeConfig], value.count == 108 else { return nil }
        func fee(_ offset: Int) -> Fee { Fee(basisPoints: UInt16(value.number(offset + 16, 2)), maximum: value.number(offset + 8, 8)) }
        return (fee(72), fee(90), value.number(90, 8))
    }

    /// One policy for all four wallets: an extension that can change what a transfer
    /// does, or that this version does not know, stops the payment.
    func requireSendable() throws {
        guard isWhole else { throw TransferRefusal("This token carries more data than Fearless can check, so it cannot be sent from here.") }
        for (tag, value) in extensions.records {
            switch SolanaExtensions.Kind(rawValue: tag) {
            case .metadataPointer, .tokenMetadata, .groupPointer, .tokenGroup, .groupMemberPointer, .tokenGroupMember,
                 .mintCloseAuthority, .permanentDelegate, .confidentialTransferMint, .defaultAccountState:
                continue
            case .transferFeeConfig:
                guard value.count == 108 else { throw Self.unreadable }
            case .confidentialTransferFeeConfig:
                guard extensions[.transferFeeConfig] != nil, !chargesFee else {
                    throw TransferRefusal("This token charges a confidential transfer fee, which Fearless cannot show. It cannot be sent from here.")
                }
            case .transferHook:
                guard value.count == 64 else { throw Self.unreadable }
                guard value.suffix(32).allSatisfy({ $0 == 0 }) else {
                    throw TransferRefusal("This token runs its issuer’s own program on every transfer. Fearless cannot check that program, so the token cannot be sent from here.")
                }
            case .pausableConfig:
                guard value.count == 33 else { throw Self.unreadable }
                guard value.last == 0 else { throw TransferRefusal("The issuer has paused all transfers of this token.") }
            case .nonTransferable:
                throw TransferRefusal("This token cannot be transferred. It stays with the account it was issued to.")
            case .interestBearingConfig:
                throw TransferRefusal("The shown amount of this token grows with interest and differs from the amount a transfer moves. It cannot be sent from here yet.")
            case .scaledUiAmountConfig:
                throw TransferRefusal("The shown amount of this token is scaled by its issuer and differs from the amount a transfer moves. It cannot be sent from here yet.")
            default:
                throw TransferRefusal("This token uses a feature (extension \(tag)) that Fearless does not know, so it cannot be sent from here.")
            }
        }
    }

    private static let unreadable = TransferRefusal("The rules of this token cannot be read, so it cannot be sent from here.")
}

/// A token account of either program: who owns how much of which mint.
struct SolanaHolding: Equatable {
    /// Token-2022 wraps SOL under its own mint address.
    static let wrappedSOL: Set<String> = [SolanaPrograms.wrapped, "9pan9bMn5HatX4EJdBwg9VgCa7Uz5HL8N1m5D3NDXejP"]
    let address: String
    let mint: String
    let program: String
    let owner: String
    let units: UInt64
    let isFrozen: Bool
    private let extensions: [UInt16: Data]
    private let isWhole: Bool

    init?(_ row: SolanaChainAccount, address: String) {
        let bytes = row.bytes
        guard !row.executable, SolanaPrograms.isToken(row.program), bytes.count >= 165,
              row.program == SolanaPrograms.token2022 ? row.space >= 165 : row.space == 165,
              let mint = row.key(at: 0), let owner = row.key(at: 32), [1, 2].contains(bytes[108]),
              bytes[109..<113].allSatisfy({ $0 == 0 }) || Self.wrappedSOL.contains(mint),
              let extensions = SolanaExtensions(bytes, account: 2) else { return nil }
        self.address = address
        self.mint = mint
        self.owner = owner
        program = row.program
        units = bytes.number(64, 8)
        isFrozen = bytes[108] == 2
        self.extensions = Dictionary(extensions.records.map { ($0.tag, $0.value) }, uniquingKeysWith: { first, _ in first })
        isWhole = row.space == UInt64(bytes.count) && extensions.isWhole
    }

    /// What an account needs in order to receive does not matter when it pays.
    func requireUsable(toReceive: Bool) throws {
        guard isWhole else { throw TransferRefusal("A token account of this transfer carries more data than Fearless can check.") }
        for (tag, value) in extensions {
            switch SolanaExtensions.Kind(rawValue: tag) {
            case .immutableOwner, .transferFeeAmount, .transferHookAccount, .pausableAccount, .cpiGuard:
                continue
            case .confidentialTransferAccount:
                // Byte 262 is allow_non_confidential_credits.
                guard !toReceive || (value.count == 295 && value.dropFirst(262).first == 1) else {
                    throw TransferRefusal("The recipient’s account accepts only confidential payments of this token, which Fearless cannot make.")
                }
            case .memoTransfer:
                guard !toReceive || value == Data([0]) else {
                    throw TransferRefusal("The recipient’s account only accepts payments with a memo, which Fearless cannot add for Solana yet.")
                }
            default:
                throw TransferRefusal("A token account of this transfer uses a feature (extension \(tag)) that Fearless does not know.")
            }
        }
    }
}
