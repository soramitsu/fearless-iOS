import Foundation

/// The extensions of the Token-2022 program that the wallet knows, by the number the program stores.
enum SolanaTokenExtension: UInt16, CaseIterable {
    case transferFeeConfig = 1
    case transferFeeAmount = 2
    case mintCloseAuthority = 3
    case confidentialTransferMint = 4
    case confidentialTransferAccount = 5
    case defaultAccountState = 6
    case immutableOwner = 7
    case memoTransfer = 8
    case nonTransferable = 9
    case interestBearingConfig = 10
    case cpiGuard = 11
    case permanentDelegate = 12
    case nonTransferableAccount = 13
    case transferHook = 14
    case transferHookAccount = 15
    case confidentialTransferFeeConfig = 16
    case confidentialTransferFeeAmount = 17
    case metadataPointer = 18
    case tokenMetadata = 19
    case groupPointer = 20
    case tokenGroup = 21
    case groupMemberPointer = 22
    case tokenGroupMember = 23
    case confidentialMintBurn = 24
    case scaledUiAmountConfig = 25
    case pausableConfig = 26
    case pausableAccount = 27

    /// The bytes of its data; nil for the one whose length varies.
    var length: Int? {
        switch self {
        case .transferFeeConfig: return 108
        case .transferFeeAmount: return 8
        case .mintCloseAuthority, .permanentDelegate: return 32
        case .confidentialTransferMint: return 65
        case .confidentialTransferAccount: return 295
        case .defaultAccountState, .memoTransfer, .cpiGuard, .transferHookAccount: return 1
        case .immutableOwner, .nonTransferable, .nonTransferableAccount, .pausableAccount: return 0
        case .interestBearingConfig: return 52
        case .transferHook, .metadataPointer, .groupPointer, .groupMemberPointer,
             .confidentialTransferFeeAmount: return 64
        case .confidentialTransferFeeConfig: return 129
        case .tokenMetadata: return nil
        case .tokenGroup: return 80
        case .tokenGroupMember: return 72
        case .confidentialMintBurn: return 196
        case .scaledUiAmountConfig: return 56
        case .pausableConfig: return 33
        }
    }
}

/// Decides from the mint and the token accounts, as a node returned them just now, whether the wallet can send a token
/// so that the recipient gets exactly the amount shown.
enum SolanaToken2022Policy {
    enum Side {
        case sender
        case recipient
    }

    static let accountSize = 165
    static let mintSize = 82

    /// - Returns: The size of an associated account that the transfer would open for the recipient.
    static func checkMint(_ bytes: Data, recipientHasAccount: Bool) throws -> Int {
        let extensions = try read(bytes, plainSize: mintSize, type: 1)
        var newAccountSize = SolanaTokenProgram.token2022.associatedAccountSize
        // The reasons that no change on the recipient's side can remove come first.
        for kind in extensions.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let data = extensions[kind] ?? []
            switch kind {
            case .metadataPointer, .tokenMetadata, .groupPointer, .tokenGroup, .groupMemberPointer, .tokenGroupMember,
                 .mintCloseAuthority, .permanentDelegate, .confidentialTransferMint:
                break
            case .transferFeeConfig:
                guard hasNoTransferFee(data) else { throw SolanaTransferRefusal.tokenChargesTransferFee }
                newAccountSize += 12
            case .confidentialTransferFeeConfig:
                guard let fee = extensions[.transferFeeConfig] else {
                    throw SolanaTransferRefusal.unsupportedTokenExtension
                }
                guard hasNoTransferFee(fee) else { throw SolanaTransferRefusal.tokenChargesTransferFee }
            case .transferHook:
                guard data[32 ..< 64].allSatisfy({ $0 == 0 }) else { throw SolanaTransferRefusal.tokenUsesTransferHook }
                newAccountSize += 5
            case .pausableConfig:
                guard data[32] == 0 else { throw SolanaTransferRefusal.tokenIsPaused }
                newAccountSize += 4
            case .defaultAccountState:
                guard data[0] == 1 || recipientHasAccount else { throw SolanaTransferRefusal.tokenAccountsStartFrozen }
            case .nonTransferable:
                throw SolanaTransferRefusal.tokenNotTransferable
            case .interestBearingConfig, .scaledUiAmountConfig:
                throw SolanaTransferRefusal.tokenAmountIsScaled
            case .transferFeeAmount, .confidentialTransferAccount, .immutableOwner, .memoTransfer, .cpiGuard,
                 .nonTransferableAccount, .transferHookAccount, .confidentialTransferFeeAmount, .confidentialMintBurn,
                 .pausableAccount:
                throw SolanaTransferRefusal.unsupportedTokenExtension
            }
        }
        return newAccountSize
    }

    static func checkAccount(_ bytes: Data, side: Side) throws {
        for (kind, data) in try read(bytes, plainSize: accountSize, type: 2) {
            switch kind {
            case .immutableOwner, .transferFeeAmount, .transferHookAccount, .pausableAccount, .cpiGuard:
                break
            case .memoTransfer:
                guard side == .sender || data[0] == 0 else { throw SolanaTransferRefusal.recipientRequiresMemo }
            case .confidentialTransferAccount:
                // Behind the approval, the key and four encrypted balances, and the switch for confidential credits.
                guard side == .sender || data[262] == 1 else {
                    throw SolanaTransferRefusal.recipientTakesConfidentialOnly
                }
            default:
                throw SolanaTransferRefusal.unsupportedTokenExtension
            }
        }
    }

    /// Both the fee in force and the one that follows it are zero.
    private static func hasNoTransferFee(_ config: [UInt8]) -> Bool {
        config[88] == 0 && config[89] == 0 && config[106] == 0 && config[107] == 0
    }

    /// Extensions follow the plain account, a byte that says what the account is, and then number, length and data for
    /// each. Everything must be accounted for: a byte the wallet can't explain can change what a transfer does.
    static func read(_ data: Data, plainSize: Int, type: UInt8) throws -> [SolanaTokenExtension: [UInt8]] {
        let bytes = [UInt8](data)
        if bytes.count == plainSize { return [:] }
        guard bytes.count > accountSize + 1, bytes[accountSize] == type,
              bytes[plainSize ..< accountSize].allSatisfy({ $0 == 0 }) else {
            throw SolanaTransferRefusal.unsupportedTokenProgram
        }
        var found: [SolanaTokenExtension: [UInt8]] = [:]
        var index = accountSize + 1
        while index < bytes.count {
            // The program adds two empty bytes to an account that would be as long as a multisignature one.
            if bytes.count - index == 2, bytes.count == 357, bytes[index] == 0, bytes[index + 1] == 0 { break }
            guard bytes.count - index >= 4 else { throw SolanaTransferRefusal.unsupportedTokenProgram }
            let number = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            let length = Int(bytes[index + 2]) | Int(bytes[index + 3]) << 8
            index += 4
            guard bytes.count - index >= length else { throw SolanaTransferRefusal.unsupportedTokenProgram }
            guard let kind = SolanaTokenExtension(rawValue: number) else {
                throw SolanaTransferRefusal.unsupportedTokenExtension
            }
            guard found[kind] == nil, kind.length == nil || kind.length == length else {
                throw SolanaTransferRefusal.unsupportedTokenProgram
            }
            found[kind] = Array(bytes[index ..< index + length])
            index += length
        }
        return found
    }
}
