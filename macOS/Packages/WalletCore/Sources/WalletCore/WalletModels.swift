import Foundation

public enum CryptoType: String, Codable, Sendable, CaseIterable, Hashable {
    case sr25519
    case ed25519
    case ecdsa

    public var displayName: String {
        switch self {
        case .sr25519: return "Schnorrkel (sr25519, recommended)"
        case .ed25519: return "Edwards (ed25519)"
        case .ecdsa: return "ECDSA (secp256k1)"
        }
    }
}

/// How a wallet came to exist on this Mac.
public enum WalletOrigin: String, Codable, Sendable, Hashable {
    case created
    case mnemonic
    case seed
    case json
    case watchOnly

    public var displayName: String {
        switch self {
        case .created: return "Created on this Mac"
        case .mnemonic: return "Imported from recovery phrase"
        case .seed: return "Imported from raw seed"
        case .json: return "Imported from JSON backup"
        case .watchOnly: return "Watch-only"
        }
    }
}

/// One account of a wallet. A phrase wallet has Substrate, EVM, Solana and Bitcoin accounts.
public struct WalletAccount: Hashable, Codable, Sendable {
    public var ecosystem: Ecosystem
    public var cryptoType: CryptoType
    /// Substrate: the account public key (32 bytes, 33 for ECDSA).
    /// EVM: the 20-byte account address. Solana: the 32-byte Ed25519 public key.
    /// Bitcoin: the 33-byte compressed BIP84 account public key.
    public var publicKey: Data
    /// Hard/soft derivation path (e.g. `//polkadot`); never contains the
    /// `///password` part. Nil when empty.
    public var derivationPath: String?
    /// Public BIP32 chain code of a Bitcoin account. Absent on other ecosystems.
    public var bitcoinChainCode: Data?

    public init(
        ecosystem: Ecosystem,
        cryptoType: CryptoType,
        publicKey: Data,
        derivationPath: String?,
        bitcoinChainCode: Data? = nil
    ) {
        self.ecosystem = ecosystem
        self.cryptoType = cryptoType
        self.publicKey = publicKey
        self.derivationPath = derivationPath
        self.bitcoinChainCode = bitcoinChainCode
    }
}

public struct Wallet: Identifiable, Hashable, Codable, Sendable {
    public var id: WalletID
    public var name: String
    public var origin: WalletOrigin
    public var accounts: [WalletAccount]
    public var createdAt: Date
    /// False until the user confirmed the recovery phrase backup.
    public var isBackedUp: Bool

    public init(
        id: WalletID = WalletID(),
        name: String,
        origin: WalletOrigin,
        accounts: [WalletAccount],
        createdAt: Date = Date(),
        isBackedUp: Bool
    ) {
        self.id = id
        self.name = name
        self.origin = origin
        self.accounts = accounts
        self.createdAt = createdAt
        self.isBackedUp = isBackedUp
    }

    public var isWatchOnly: Bool { origin == .watchOnly }

    /// True when the wallet holds a recovery phrase that can be exported.
    public var hasRecoveryPhrase: Bool { origin == .created || origin == .mnemonic }

    public var ecosystems: Set<Ecosystem> {
        // Phrase wallets already own the TON and Iroha Connect identities. No new persisted secret or backup field.
        var supported = Set(accounts.map(\.ecosystem))
        if hasRecoveryPhrase { supported.formUnion([.iroha, .ton]) }
        return supported
    }

    public func account(for ecosystem: Ecosystem) -> WalletAccount? {
        accounts.first { $0.ecosystem == ecosystem }
    }
}

public enum MnemonicLength: Int, Codable, Sendable, CaseIterable, Hashable {
    case words12 = 12
    case words15 = 15
    case words18 = 18
    case words21 = 21
    case words24 = 24
}

public enum MnemonicValidation: Hashable, Sendable {
    case valid
    case invalidLength(count: Int)
    /// Index (0-based) of each word that is not in the BIP-39 English list.
    case unknownWords(indices: [Int])
    case invalidChecksum
}

/// How a Fearless client turned the `///password` of a Substrate derivation
/// path into the salt of the account's mini secret. The rules agree for
/// ASCII passwords; a non-ASCII password can open a different account under
/// each (`docs/substrate-password-vectors.json` in the repository).
public enum SubstratePasswordRule: String, Codable, Sendable, CaseIterable, Hashable {
    /// NFKD(password), as BIP-39 specifies and every Fearless app now does.
    /// New wallets always use it.
    case nfkd
    /// NFC(password), as the Fearless browser extension 4.2 did.
    case nfc
    /// The password exactly as typed, as the browser extension 3.0 and earlier did.
    case asTyped

    /// The choice shown when an import can open more than one account.
    public var title: String {
        switch self {
        case .nfkd: return "All Fearless apps"
        case .nfc: return "Earlier browser extension"
        case .asTyped: return "Browser extension 3.0, as typed"
        }
    }

    public var detail: String {
        switch self {
        case .nfkd: return "The account Fearless on iPhone, Android, Mac and the current browser extension open."
        case .nfc: return "The account the Fearless browser extension 4.2 opened for this password."
        case .asTyped: return "The account the Fearless browser extension 3.0 and earlier opened for this password."
        }
    }
}

/// Key derivation choices for an import. The defaults match the Fearless
/// iOS and Android apps, so the same phrase gives the same addresses.
public struct DerivationOptions: Hashable, Codable, Sendable {
    public var nexusAlgorithm: NexusKeyAlgorithm
    public var substrateCryptoType: CryptoType
    /// Substrate derivation path such as `//polkadot` or `//hard/soft///password`; empty for none.
    public var substrateDerivationPath: String
    /// BIP-44 path for the EVM account.
    public var evmDerivationPath: String
    /// How the `///password` of `substrateDerivationPath` salts the Substrate
    /// account. Matters only for a recovery phrase with a non-ASCII password;
    /// `.nfkd` otherwise, and always for a wallet created on this Mac.
    public var substratePasswordRule: SubstratePasswordRule

    public init(
        substrateCryptoType: CryptoType = .sr25519,
        substrateDerivationPath: String = "",
        evmDerivationPath: String = DerivationOptions.defaultEVMPath,
        substratePasswordRule: SubstratePasswordRule = .nfkd,
        nexusAlgorithm: NexusKeyAlgorithm = .ed25519
    ) {
        self.nexusAlgorithm = nexusAlgorithm
        self.substrateCryptoType = substrateCryptoType
        self.substrateDerivationPath = substrateDerivationPath
        self.evmDerivationPath = evmDerivationPath
        self.substratePasswordRule = substratePasswordRule
    }

    private enum CodingKeys: String, CodingKey {
        case substrateCryptoType, substrateDerivationPath, evmDerivationPath, substratePasswordRule, nexusAlgorithm
    }

    /// Options written before the password rule existed decode as `.nfkd`.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        nexusAlgorithm = try fields.decodeIfPresent(NexusKeyAlgorithm.self, forKey: .nexusAlgorithm) ?? .ed25519
        substrateCryptoType = try fields.decode(CryptoType.self, forKey: .substrateCryptoType)
        substrateDerivationPath = try fields.decode(String.self, forKey: .substrateDerivationPath)
        evmDerivationPath = try fields.decode(String.self, forKey: .evmDerivationPath)
        substratePasswordRule = try fields.decodeIfPresent(SubstratePasswordRule.self, forKey: .substratePasswordRule) ?? .nfkd
    }

    public static let defaultEVMPath = "m/44'/60'/0'/0/0"
    public static let standard = DerivationOptions()
}

public enum WalletImportSource: Sendable, Hashable {
    /// A phrase this Mac just generated with `generateMnemonic`. Stored with
    /// origin `.created` and `isBackedUp == false` until `markBackedUp`.
    case created(words: [String], options: DerivationOptions)
    /// An existing BIP-39 phrase; gives Substrate, EVM, Solana and Bitcoin accounts.
    /// Stored with origin `.mnemonic` and counted as backed up.
    case mnemonic(words: [String], options: DerivationOptions)
    /// Raw 32-byte seed (Substrate or Solana) or private key (EVM), hex with or without `0x`.
    case seed(hex: String, ecosystem: Ecosystem, options: DerivationOptions)
    /// Polkadot.js / Fearless JSON keystore with its password.
    case json(data: Data, password: String)
    /// Addresses only; cannot sign.
    case watchOnly(substrateAddress: String?, evmAddress: String?, solanaAddress: String? = nil)
}

/// A recovery phrase with everything needed to restore the same accounts.
/// The Substrate path may contain a `///password` part: show it only after
/// the user re-authenticated.
public struct MnemonicBackup: Hashable, Sendable {
    public var words: [String]
    public var options: DerivationOptions

    public init(words: [String], options: DerivationOptions) {
        self.words = words
        self.options = options
    }

    /// True when restoring needs more than the words (non-default crypto type or paths).
    public var needsDerivationDetails: Bool { options != .standard }
}

/// Addresses a source would produce, shown before the user commits an import.
public struct WalletAddressPreview: Hashable, Codable, Sendable {
    /// Substrate address formatted for Polkadot (SS58 prefix 0).
    public var substrate: String?
    /// EIP-55 checksummed EVM address.
    public var evm: String?
    /// First Bitcoin mainnet receive address.
    public var bitcoin: String?

    /// Base58 Solana account address.
    public var solana: String?

    public init(substrate: String?, evm: String?, solana: String? = nil, bitcoin: String? = nil) {
        self.substrate = substrate
        self.evm = evm
        self.solana = solana
        self.bitcoin = bitcoin
    }
}

/// One account an import can open, with the exact options that open it.
public struct WalletImportCandidate: Hashable, Sendable {
    /// The source's options with the password rule of this account.
    public var options: DerivationOptions
    public var preview: WalletAddressPreview

    public init(options: DerivationOptions, preview: WalletAddressPreview) {
        self.options = options
        self.preview = preview
    }

    public var passwordRule: SubstratePasswordRule { options.substratePasswordRule }
}

extension WalletImportSource {
    /// The same source with `options` in place of its own; unchanged when it has none.
    public func replacingOptions(_ options: DerivationOptions) -> WalletImportSource {
        switch self {
        case let .created(words, _): return .created(words: words, options: options)
        case let .mnemonic(words, _): return .mnemonic(words: words, options: options)
        case let .seed(hex, ecosystem, _): return .seed(hex: hex, ecosystem: ecosystem, options: options)
        case .json, .watchOnly: return self
        }
    }

    /// The derivation options the source carries, if any.
    public var derivationOptions: DerivationOptions? {
        switch self {
        case let .created(_, options), let .mnemonic(_, options), let .seed(_, _, options): return options
        case .json, .watchOnly: return nil
        }
    }
}
