import CryptoKit
import Foundation
import IrohaCrypto
import SSFCrypto
import SSFKeyPair
import SSFModels
import SSFSigner
import SSFUtils
import WalletCore
import struct Web3.EthereumAddress

extension WalletCore.CryptoType {
    var native: SSFModels.CryptoType {
        switch self {
        case .sr25519: return .sr25519
        case .ed25519: return .ed25519
        case .ecdsa: return .ecdsa
        }
    }
}

/// The vault owns this record. In particular, derivation paths can contain a password.
struct WalletSecret: Codable {
    var entropy: Data?
    // Existing encrypted vault records predate this field and use Ed25519.
    fileprivate var nexusAlgorithm: NexusKeyAlgorithm?
    fileprivate var rawSeed: Data?
    fileprivate var keys: [Key]
    fileprivate(set) var bitcoinAccount: WalletAccount?

    fileprivate struct Key: Codable {
        let ecosystem: Ecosystem
        let type: WalletCore.CryptoType
        let path: String?
        let publicKey: Data
        let secretKey: Data
        /// How the path's `///password` salted a Substrate phrase account, as
        /// the rule's raw value. Nil means `.nfkd`, which records written
        /// before the rule existed used. Kept as text so a rule a later version
        /// adds reads as unknown instead of failing the whole vault decode.
        var passwordRule: String?

        var rule: WalletCore.SubstratePasswordRule? {
            passwordRule.flatMap(WalletCore.SubstratePasswordRule.init(rawValue:))
        }

        func account() throws -> WalletAccount {
            let identifier = ecosystem == .evm ? try publicKey.ethereumAddressFromPublicKey() : publicKey
            let publicPath = path.map { String($0[..<($0.range(of: "///")?.lowerBound ?? $0.endIndex)]) }
            return WalletAccount(
                ecosystem: ecosystem, cryptoType: type, publicKey: identifier,
                derivationPath: publicPath?.isEmpty == false ? publicPath : nil
            )
        }
    }

    func accounts() throws -> [WalletAccount] {
        var accounts = try keys.map { try $0.account() }
        if let bitcoinAccount { accounts.append(bitcoinAccount) }
        return accounts
    }

    mutating func provisionBitcoinAccount() throws {
        guard bitcoinAccount == nil else { return }
        let (phrase, passphrase) = try bitcoinPhrase()
        let descriptor = try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: phrase, passphrase: passphrase)
        bitcoinAccount = WalletAccount(
            ecosystem: .bitcoin,
            cryptoType: .ecdsa,
            publicKey: descriptor.publicKey,
            derivationPath: BitcoinKeyDerivation.Network.mainnet.accountPath,
            bitcoinChainCode: descriptor.chainCode
        )
    }

    func wrappedBitcoinDescriptor() throws -> BitcoinKeyDerivation.AccountDescriptor {
        guard let bitcoinAccount else { throw WalletError.unsupportedChain }
        let (phrase, passphrase) = try bitcoinPhrase()
        let native = try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: phrase, passphrase: passphrase)
        guard native == (try WalletKeys.bitcoinDescriptor(bitcoinAccount)) else { throw WalletError.invalidSeed }
        return try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: phrase, passphrase: passphrase, purpose: .wrapped)
    }

    func bitcoinSigningKeys(
        paths: [String],
        wrapped: BitcoinKeyDerivation.AccountDescriptor? = nil
    ) throws -> [String: Data] {
        guard let bitcoinAccount else { throw WalletError.unsupportedChain }
        let descriptor = try WalletKeys.bitcoinDescriptor(bitcoinAccount)
        let (phrase, passphrase) = try bitcoinPhrase()
        var signingKeys: [String: Data] = [:]
        for path in Set(paths) {
            guard let child = try? BitcoinKeyDerivation.Purpose.spendingPath(path, network: .mainnet),
                  let account = child.purpose == .native ? descriptor : wrapped,
                  account.purpose == child.purpose, account.network == .mainnet else { throw WalletError.invalidSeed }
            let key = try BitcoinKeyDerivation.deriveKey(mnemonic: phrase, passphrase: passphrase, derivationPath: path)
            guard key.publicKey == (try account.publicKey(change: child.change, index: child.index)) else {
                throw WalletError.storage("Bitcoin signing account failed verification.")
            }
            signingKeys[path] = key.privateKey
        }
        return signingKeys
    }

    private func bitcoinPhrase() throws -> (String, String) {
        guard let entropy else { throw WalletError.invalidMnemonic }
        let phrase = try IRMnemonicCreator().mnemonic(fromEntropy: entropy).allWords().joined(separator: " ")
        let passphrase = try WalletKeys.bitcoinPassphrase(
            substratePath: keys.first { $0.ecosystem == .substrate }?.path,
            evmPath: keys.first { $0.ecosystem == .evm }?.path
        )
        return (phrase, passphrase)
    }

    func universalWalletKey(children: [UInt32]) throws -> Curve25519.Signing.PrivateKey {
        guard let entropy else { throw WalletError.invalidMnemonic }
        let phrase = try IRMnemonicCreator().mnemonic(fromEntropy: entropy).allWords().joined(separator: " ")
        // Universal accounts use BIP39 with the Substrate path password, falling back to EVM.
        let substratePath = keys.first { $0.ecosystem == .substrate }?.path ?? ""
        let evmPath = keys.first { $0.ecosystem == .evm }?.path ?? ""
        let substratePassword = try WalletKeys.junctions(substratePath, ethereum: false).password
        let evmPassword = try WalletKeys.junctions(evmPath, ethereum: true).password
        let password = [substratePassword, evmPassword].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        return try HardenedEd25519.derive(mnemonic: phrase, passphrase: password, children: children)
    }

    mutating func provisionSolanaAccount() throws {
        guard !keys.contains(where: { $0.ecosystem == .solana }) else { return }
        let derived = try universalWalletKey(children: [44, 501, 0, 0])
        keys.append(Key(ecosystem: .solana, type: .ed25519, path: "m/44'/501'/0'/0'",
                        publicKey: derived.publicKey.rawRepresentation, secretKey: derived.rawRepresentation))
    }

    func nexusPublicKey() throws -> Data {
        let algorithm = nexusAlgorithm ?? .ed25519
        guard algorithm.available else { throw WalletError.unknown("ML-DSA requires macOS 26 or later.") }
        if algorithm == .secp256k1 {
            let (phrase, password) = try bitcoinPhrase()
            return try BitcoinKeyDerivation.deriveKey(mnemonic: phrase, passphrase: password, derivationPath: "m/44'/617'/0'/0'").publicKey
        }
        let child = try universalWalletKey(children: [44, 617, 0, 0])
        if algorithm == .ed25519 { return child.publicKey.rawRepresentation }
        return try algorithm.postQuantumKey(childSeed: child.rawRepresentation).publicKey
    }

    func requireNexusSigner() throws {
        guard (nexusAlgorithm ?? .ed25519) == .ed25519 else {
            throw WalletError.transferRejected("This Mac can sign Nexus transfers and IrohaConnect requests only with Ed25519.")
        }
    }

    func proveIrohaConnection(_ challenge: IrohaConnectionChallenge) throws -> IrohaConnectionProof {
        try requireNexusSigner()
        let key = try universalWalletKey(children: [44, 617, 0, 0])
        let publicKey = key.publicKey.rawRepresentation
        let accountID = try challenge.network.accountAddress(publicKey: publicKey)
        let signature = try key.signature(for: challenge.preimage(accountID: accountID, publicKey: publicKey))
        return IrohaConnectionProof(accountID: accountID, publicKey: publicKey, signature: signature)
    }

    func signIrohaTransaction(_ transaction: IrohaReviewedTransaction) throws -> Data {
        try requireNexusSigner()
        let key = try universalWalletKey(children: [44, 617, 0, 0])
        let publicKey = key.publicKey.rawRepresentation
        let account = try transaction.network.accountAddress(publicKey: publicKey)
        guard transaction.account == account, transaction.publicKey == publicKey else {
            throw IrohaTransactionReviewError.accountMismatch
        }
        // Recheck the exact bytes, trusted digests and expiry after vault authorization completes.
        let hash: (Data) throws -> Data = { data in
            var digest = try (data as NSData).blake2b(32)
            digest[31] |= 1
            return digest
        }
        _ = try IrohaReviewedTransaction(payload: transaction.payload, network: transaction.network, networkID: transaction.networkID,
                                         publicKey: publicKey, account: account, irohaHash: hash)
        return try key.signature(for: hash(transaction.payload))
    }

    func mnemonicBackup() throws -> MnemonicBackup {
        guard let entropy,
              let substrate = keys.first(where: { $0.ecosystem == .substrate }),
              let evm = keys.first(where: { $0.ecosystem == .evm }), let evmPath = evm.path else {
            throw WalletError.invalidMnemonic
        }
        // A rule from a later version: the words alone would restore another account.
        if substrate.passwordRule != nil, substrate.rule == nil {
            throw WalletError.unknown("A newer version of Fearless imported this wallet. Update Fearless to view its backup.")
        }
        return try MnemonicBackup(
            words: IRMnemonicCreator().mnemonic(fromEntropy: entropy).allWords(),
            options: DerivationOptions(
                substrateCryptoType: substrate.type, substrateDerivationPath: substrate.path ?? "",
                evmDerivationPath: evmPath, substratePasswordRule: substrate.rule ?? .nfkd,
                nexusAlgorithm: nexusAlgorithm ?? .ed25519
            )
        )
    }

    func fileMaterial(name: String) throws -> WalletFileMaterial {
        let material: WalletFileMaterial
        if entropy != nil {
            let phrase = try mnemonicBackup()
            material = .phrase(words: phrase.words, options: phrase.options)
        } else if let rawSeed, let account = keys.first, keys.count == 1 {
            material = .seed(hex: rawSeed.map { String(format: "%02x", $0) }.joined(), ecosystem: account.ecosystem,
                             options: DerivationOptions(substrateCryptoType: account.type, substrateDerivationPath: account.path ?? ""))
        } else if keys.count == 1, let account = keys.first {
            // JSON-imported signers do not necessarily retain a 32-byte seed. Preserve the original
            // signing scheme using the same verified keystore importer as a standalone JSON export.
            let password = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
            material = try .keystore(data: exportJSON(ecosystem: account.ecosystem, name: name, password: password), password: password)
        } else {
            throw WalletError.storage("This wallet’s signing accounts cannot be backed up together.")
        }
        let restored = try WalletKeys.importSource(material.source)
        guard try restored.accounts == accounts(), restored.secret?.nexusAlgorithm == nexusAlgorithm else {
            throw WalletError.storage("The backup does not reproduce every signing account.")
        }
        return material
    }

    func exportJSON(ecosystem: Ecosystem, name: String, password: String) throws -> Data {
        guard PasswordPolicy.isAcceptable(password) else { throw WalletError.passwordTooWeak }
        guard ecosystem != .solana else { throw WalletError.unsupportedChain }
        guard let key = keys.first(where: { $0.ecosystem == ecosystem }) else { throw WalletError.unsupportedChain }
        let address = try WalletKeys.address(key.account(), prefix: 42)
        // Polkadot.js writes the NaCl Ed25519 secret as seed || public key.
        let exportedSecret = key.type == .ed25519 ? key.secretKey + key.publicKey : key.secretKey
        let data = KeystoreData(
            address: address,
            secretKeyData: exportedSecret,
            publicKeyData: key.publicKey,
            cryptoType: key.type.native
        )
        let json = try KeystoreBuilder().with(name: name).build(
            from: data,
            password: password,
            isEthereum: ecosystem == .evm
        )
        return try JSONEncoder().encode(json)
    }

    /// For EVM, pass the unsigned RLP envelope including any transaction type byte.
    /// For Substrate, the extrinsic encoder owns the >256-byte payload rule.
    func sign(_ payload: Data, ecosystem: Ecosystem) throws -> Data {
        guard let key = keys.first(where: { $0.ecosystem == ecosystem }) else { throw WalletError.unsupportedChain }
        if ecosystem == .solana {
            let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: key.secretKey)
            guard privateKey.publicKey.rawRepresentation == key.publicKey else {
                throw WalletError.storage("The Solana signing key does not match this account.")
            }
            return try privateKey.signature(for: payload)
        }
        if ecosystem == .substrate, key.type == .ecdsa {
            // Match fearless/Common/Crypto/SigningWrapperProtocol.signEcdsa exactly.
            let privateKey = try SECPrivateKey(rawData: key.secretKey)
            return try SECSigner(privateKey: privateKey).sign(payload.blake2b32()).rawData()
        }
        let signer = TransactionSignerAssembly.signer(
            for: ecosystem == .evm ? .ethereum : .substrate,
            publicKeyData: key.publicKey,
            secretKeyData: key.secretKey,
            cryptoType: key.type.native
        )
        return try signer.sign(payload).rawData()
    }
}

enum WalletKeys {
    typealias Imported = (accounts: [WalletAccount], secret: WalletSecret?, origin: WalletOrigin)
    private typealias Key = WalletSecret.Key

    static func importSource(_ source: WalletImportSource) throws -> Imported {
        do { return try resolve(source) }
        catch let error as WalletError { throw error }
        catch {
            switch source {
            case .watchOnly: throw WalletError.invalidAddress("Enter a valid account address.")
            case .seed: throw WalletError.invalidSeed
            case .mnemonic, .created: throw WalletError.unknown("The derivation path is invalid for this signing scheme.")
            case .json: throw WalletError.invalidJSON("Invalid key or unsupported backup format.")
            }
        }
    }

    private static func resolve(_ source: WalletImportSource) throws -> Imported {
        switch source {
        case let .created(words, options):
            // A phrase made on this Mac always salts its password by NFKD.
            var current = options
            current.substratePasswordRule = .nfkd
            let restored = try resolve(.mnemonic(words: words, options: current))
            return (restored.accounts, restored.secret, .created)
        case let .mnemonic(words, options):
            let phrase = words.joined(separator: " ")
            guard MnemonicLength(rawValue: words.count) != nil,
                  let mnemonic = try? MnemonicCreatorImpl().mnemonic(fromList: phrase) else {
                throw WalletError.invalidMnemonic
            }
            let path = options.substrateDerivationPath
            let rule = options.substratePasswordRule
            let reading = try SubstrateReading(path, rule: rule)
            let subSeed = try miniSeed(phrase: phrase, entropy: mnemonic.entropy(), password: reading.password, rule: rule)
            var substrate = try substrateKey(
                seed: subSeed,
                type: options.substrateCryptoType,
                junctions: reading.junctions,
                path: path
            )
            // Only a rule that reads the junctions or the salt differently is worth recording.
            if try !reading.derivesLike(SubstrateReading(path, rule: .nfkd)) {
                substrate.passwordRule = rule.rawValue
            }
            let evmJunctions = try junctions(options.evmDerivationPath, ethereum: true)
            let evmSeed = try BIP32SeedFactory().deriveSeed(from: phrase, password: evmJunctions.password ?? "").seed
            let ethPair = try BIP32KeypairFactory().createKeypairFromSeed(
                evmSeed,
                chaincodeList: evmJunctions.chaincodes
            )
            let ethereum = Key(
                ecosystem: .evm,
                type: .ecdsa,
                path: options.evmDerivationPath,
                publicKey: ethPair.publicKey().rawData(),
                secretKey: ethPair.privateKey().rawData()
            )
            return try imported(keys: [substrate, ethereum], entropy: mnemonic.entropy(), origin: .mnemonic,
                                nexusAlgorithm: options.nexusAlgorithm)
        case let .seed(hex, ecosystem, options):
            guard ecosystem != .bitcoin, ecosystem != .iroha, ecosystem != .ton, let seed = strictHex(hex, bytes: 32) else { throw WalletError.invalidSeed }
            let key: Key
            if ecosystem == .solana {
                let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
                key = Key(ecosystem: .solana, type: .ed25519, path: nil,
                          publicKey: privateKey.publicKey.rawRepresentation, secretKey: seed)
            } else if ecosystem == .evm {
                let pair = try SECKeyFactory().derive(fromPrivateKey: SECPrivateKey(rawData: seed))
                key = Key(
                    ecosystem: .evm,
                    type: .ecdsa,
                    path: nil,
                    publicKey: pair.publicKey().rawData(),
                    secretKey: seed
                )
            } else {
                let path = options.substrateDerivationPath
                key = try substrateKey(
                    seed: seed,
                    type: options.substrateCryptoType,
                    junctions: junctions(path, ethereum: false),
                    path: path
                )
            }
            return try imported(keys: [key], rawSeed: seed, origin: .seed)
        case let .json(data, password):
            return try imported(keys: [readJSON(data, password: password)], origin: .json)
        case let .watchOnly(substrate, evm, solana):
            var accounts: [WalletAccount] = []
            if let substrate {
                let decoded = try decodeSS58(substrate)
                // An SS58 address encodes an account id. Its signing scheme is undisclosed.
                accounts.append(WalletAccount(
                    ecosystem: .substrate,
                    cryptoType: .sr25519,
                    publicKey: decoded.id,
                    derivationPath: nil
                ))
            }
            if let evm {
                let identifier = try decodeEthereum(evm)
                accounts.append(WalletAccount(
                    ecosystem: .evm,
                    cryptoType: .ecdsa,
                    publicKey: identifier,
                    derivationPath: nil
                ))
            }
            if let solana {
                guard let publicKey = SolanaWire.decode(solana) else {
                    throw WalletError.invalidAddress("Enter a valid Solana address.")
                }
                accounts.append(WalletAccount(ecosystem: .solana, cryptoType: .ed25519,
                                              publicKey: publicKey, derivationPath: nil))
            }
            guard !accounts.isEmpty else { throw WalletError.invalidAddress("Enter at least one address.") }
            return (accounts, nil, .watchOnly)
        }
    }

    /// The source's own options first, which is exactly what importing the
    /// source stores, then each other rule (in the order nfkd, nfc, as typed)
    /// that opens a different Substrate account (recovery phrases only).
    static func candidates(_ source: WalletImportSource) throws -> [(options: DerivationOptions, accounts: [WalletAccount])] {
        guard case let .mnemonic(words, options) = source else {
            var own = source.derivationOptions ?? .standard
            if case .created = source { own.substratePasswordRule = .nfkd }
            return try [(own, importSource(source).accounts)]
        }
        let path = options.substrateDerivationPath
        var listed = try [(options: options, accounts: importSource(source).accounts)]
        var readings = try [SubstrateReading(path, rule: options.substratePasswordRule)]
        for rule in WalletCore.SubstratePasswordRule.allCases where rule != options.substratePasswordRule {
            // A rule that reads the path like a listed one opens that one's account.
            guard let reading = try? SubstrateReading(path, rule: rule),
                  !readings.contains(where: reading.derivesLike) else { continue }
            readings.append(reading)
            var ruled = options
            ruled.substratePasswordRule = rule
            guard let accounts = try? importSource(.mnemonic(words: words, options: ruled)).accounts,
                  !listed.contains(where: { substrateKey(of: $0.accounts) == substrateKey(of: accounts) })
            else { continue }
            listed.append((ruled, accounts))
        }
        return listed
    }

    private static func substrateKey(of accounts: [WalletAccount]) -> Data? {
        accounts.first { $0.ecosystem == .substrate }?.publicKey
    }

    /// How a password rule reads a Substrate derivation path. The browser
    /// extension 4.2 (@polkadot/util-crypto 14 `keyExtractSuri`) normalised
    /// the whole secret URI to NFC, so `.nfc` reads the junctions from the
    /// NFC path too; `.nfkd` (iOS, Android) and `.asTyped` (extension 3.0)
    /// read them exactly as typed.
    private struct SubstrateReading {
        let junctions: JunctionResult
        /// Compared as bytes: Swift `==` treats canonically equivalent strings as equal.
        let salt: Data

        var password: String {
            junctions.password ?? ""
        }

        init(_ path: String, rule: WalletCore.SubstratePasswordRule) throws {
            let read = rule == .nfc ? path.precomposedStringWithCanonicalMapping : path
            junctions = try WalletKeys.junctions(read, ethereum: false)
            salt = WalletKeys.saltPassword(junctions.password ?? "", rule: rule)
        }

        /// The same chain codes and salt open the same account under every signing scheme.
        func derivesLike(_ other: SubstrateReading) -> Bool {
            junctions.chaincodes == other.junctions.chaincodes && salt == other.salt
        }
    }

    private static func saltPassword(_ password: String, rule: WalletCore.SubstratePasswordRule) -> Data {
        switch rule {
        case .nfkd: return Data(password.decomposedStringWithCompatibilityMapping.utf8)
        case .nfc: return Data(password.precomposedStringWithCanonicalMapping.utf8)
        case .asTyped: return Data(password.utf8)
        }
    }

    /// The 32-byte Substrate mini secret. `.nfkd` is the derivation Fearless
    /// has always used (`SeedFactory`); the others salt with the bytes as read.
    /// Follows fearless/Common/Model/SubstratePasswordRule.swift.
    private static func miniSeed(
        phrase: String,
        entropy: Data,
        password: String,
        rule: WalletCore.SubstratePasswordRule
    ) throws -> Data {
        let salted = saltPassword(password, rule: rule)
        if salted == saltPassword(password, rule: .nfkd) {
            return try SeedFactory().deriveSeed(from: phrase, password: password).seed.miniSeed
        }
        let salt = Data("mnemonic".utf8) + salted
        return try IRBIP39KeyDeriviation().deriveKey(from: entropy, salt: salt, length: 64).miniSeed
    }

    private static func imported(
        keys: [Key],
        entropy: Data? = nil,
        rawSeed: Data? = nil,
        origin: WalletOrigin,
        nexusAlgorithm: NexusKeyAlgorithm = .ed25519
    ) throws -> Imported {
        var secret = WalletSecret(entropy: entropy, rawSeed: rawSeed, keys: keys)
        if entropy != nil {
            if nexusAlgorithm != .ed25519 {
                secret.nexusAlgorithm = nexusAlgorithm
                _ = try secret.nexusPublicKey()
            }
            try secret.provisionSolanaAccount()
            try secret.provisionBitcoinAccount()
        }
        return try (secret.accounts(), secret, origin)
    }

    /// Matches the BIP39 passphrase used by Fearless iOS for universal accounts.
    fileprivate static func bitcoinPassphrase(substratePath: String?, evmPath: String?) throws -> String {
        if let substratePath, let password = try junctions(substratePath, ethereum: false).password, !password.isEmpty {
            return password
        }
        if let evmPath, let password = try junctions(evmPath, ethereum: true).password, !password.isEmpty {
            return password
        }
        return ""
    }

    fileprivate static func junctions(_ path: String, ethereum: Bool) throws -> JunctionResult {
        var nativePath = path
        if ethereum, path == "m" {
            nativePath = ""
        }
        if ethereum, path.hasPrefix("m/") {
            let suffix = path.range(of: "///")?.lowerBound ?? path.endIndex
            let bip32 = path[..<suffix]
            let components = bip32 == "m" ? [] : bip32.dropFirst(2).split(
                separator: "/",
                omittingEmptySubsequences: false
            )
            var translated = ""
            for component in components {
                let hardened = component.last == "'"
                let digits = hardened ? component.dropLast() : component[...]
                guard !digits.isEmpty, digits.utf8.allSatisfy({ (48 ... 57).contains($0) }) else {
                    throw WalletError.invalidSeed
                }
                translated += (hardened ? "//" : "/") + digits
            }
            nativePath = translated + path[suffix...]
        }
        if nativePath.isEmpty {
            return JunctionResult(chaincodes: [], password: nil)
        }
        let factory: JunctionFactory = ethereum ? BIP32JunctionFactory() : SubstrateJunctionFactory()
        return try factory.parse(path: nativePath)
    }

    private static func substrateKey(
        seed: Data,
        type: WalletCore.CryptoType,
        junctions: JunctionResult,
        path: String?
    ) throws -> Key {
        let factory: KeypairFactoryProtocol
        switch type {
        case .sr25519: factory = SR25519KeypairFactory()
        case .ed25519: factory = Ed25519KeypairFactory()
        case .ecdsa: factory = EcdsaKeypairFactory()
        }
        let pair = try factory.createKeypairFromSeed(seed, chaincodeList: junctions.chaincodes)
        let signingKey: Data
        if let derivable = factory as? DerivableSeedFactoryProtocol {
            signingKey = try derivable.deriveChildSeedFromParent(seed, chaincodeList: junctions.chaincodes)
        } else {
            signingKey = pair.privateKey().rawData()
        }
        return Key(
            ecosystem: .substrate,
            type: type,
            path: path,
            publicKey: pair.publicKey().rawData(),
            secretKey: signingKey
        )
    }

    private static func readJSON(_ data: Data, password: String) throws -> Key {
        guard data.count <= 1_048_576 else { throw WalletError.invalidJSON("Backup is too large.") }
        let definition = try JSONDecoder().decode(KeystoreDefinition.self, from: data)
        let encoding = definition.encoding
        guard encoding.content.count == 2, encoding.content[0] == "pkcs8",
              encoding.type.isEmpty || encoding.type == ["scrypt", "xsalsa20-poly1305"] else {
            throw WalletError.invalidJSON("Unsupported encoding.")
        }
        let isEthereum = encoding.content[1] == "ethereum"
        guard let type = isEthereum ? .ecdsa : WalletCore.CryptoType(rawValue: encoding.content[1]) else {
            throw WalletError.invalidJSON("Unsupported key type.")
        }
        // Request the unconverted PKCS#8 key bytes from the native extractor. On sr25519 its
        // legacy conversion calls a Rust ABI which requires an already validated expanded scalar.
        let raw = KeystoreDefinition(
            address: nil,
            encoded: definition.encoded,
            encoding:
            KeystoreEncoding(content: ["pkcs8", "ed25519"], type: encoding.type, version: encoding.version),
            meta: nil
        )
        let extracted: KeystoreData
        do { extracted = try KeystoreExtractor().extractFromDefinition(raw, password: password) }
        catch let error as NSError where error.domain.hasSuffix("NaclSecretBoxError") {
            throw WalletError.wrongJSONPassword
        }
        var secret = extracted.secretKeyData
        let publicKey = extracted.publicKeyData
        let mismatch = WalletError.invalidJSON("The backup keys and address do not match.")
        switch type {
        case .sr25519:
            // Schnorrkel's expanded scalar must be less than 8*l (little endian).
            let limit = try Data(hexStringSSF: "689faee7d21893c0b2e6bc17f5cef7a600000000000000000000000000000080")
            guard secret.count == 64, publicKey.count == 32, secret[0] & 7 == 0,
                  secret.prefix(32).reversed().lexicographicallyPrecedes(limit.reversed()) else { throw mismatch }
            secret = try SNPrivateKey(fromEd25519: secret).rawData()
            // The checked Native signer validates that the supplied public and secret keys match.
            _ = try SubstrateTransactionSigner(publicKeyData: publicKey, secretKeyData: secret, cryptoType: .sr25519)
                .sign(Data("Fearless backup key verification".utf8))
        case .ed25519:
            if secret.count == 64 {
                guard secret.suffix(32) == publicKey else { throw mismatch }
                secret = Data(secret.prefix(32))
            }
            guard secret.count == 32,
                  try EDKeyFactory().derive(fromSeed: secret).publicKey().rawData() == publicKey else { throw mismatch }
        case .ecdsa:
            guard secret.count == 32,
                  try SECKeyFactory().derive(fromPrivateKey: SECPrivateKey(rawData: secret)).publicKey()
                      .rawData() == publicKey
            else { throw mismatch }
        }
        let key = Key(
            ecosystem: isEthereum ? .evm : .substrate,
            type: type,
            path: nil,
            publicKey: publicKey,
            secretKey: secret
        )
        if let storedAddress = definition.address {
            let expected = try key.account().publicKey
            if isEthereum {
                guard try decodeEthereum(storedAddress) == expected else { throw mismatch }
            } else {
                let accountID = try expected.publicKeyToAccountId()
                if let hex = strictHex(storedAddress, bytes: 32) {
                    guard hex == accountID else { throw mismatch }
                } else {
                    guard try decodeSS58(storedAddress).id == accountID else { throw mismatch }
                }
            }
        }
        return key
    }

    private static func strictHex(_ input: String, bytes: Int) -> Data? {
        let value = input.hasPrefix("0x") ? input.dropFirst(2) : input[...]
        guard value.utf8.count == bytes * 2,
              value.utf8
                  .allSatisfy({ (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0) })
        else { return nil }
        return try? Data(hexStringSSF: String(value))
    }

    private static func decodeSS58(_ string: String) throws -> (id: Data, prefix: UInt16) {
        let invalid = WalletError.invalidAddress("Enter a valid SS58 address.")
        guard (3 ... 50).contains(string.utf8.count) else { throw invalid }
        let data = NSData(base58String: string) as Data
        guard let first = data.first, first < 128, data.count == (first < 64 ? 35 : 36) else { throw invalid }
        let factory = SS58AddressFactory()
        let prefix = try factory.type(fromAddress: string).uint16Value
        guard prefix != 46, prefix != 47, (prefix < 64) == (first < 64) else { throw invalid }
        let id = try factory.accountId(fromAddress: string, type: prefix)
        guard try factory.address(fromAccountId: id, type: prefix) == string else { throw invalid }
        return (id, prefix)
    }

    private static func checksum(_ address: Data) throws -> String {
        try EthereumAddress(rawAddress: Array(address)).hex(eip55: true)
    }

    private static func decodeEthereum(_ address: String) throws -> Data {
        guard address.hasPrefix("0x"), let bytes = strictHex(address, bytes: 20),
              try address == address.lowercased() || address == checksum(bytes) else {
            throw WalletError.invalidAddress("Enter a lowercase or EIP-55 checksummed EVM address.")
        }
        return bytes
    }

    static func address(_ account: WalletAccount, prefix: UInt16?) throws -> String {
        switch account.ecosystem {
        case .solana:
            guard account.publicKey.count == 32 else { throw WalletError.invalidAddress("Invalid Solana public key.") }
            return SolanaWire.base58(account.publicKey)
        case .evm: return try checksum(account.publicKey)
        case .iroha, .ton: throw WalletError.unsupportedChain
        case .bitcoin: return try bitcoinDescriptor(account).address(change: 0, index: 0)
        case .substrate:
            guard let prefix, prefix < 16384 else { throw WalletError.unsupportedChain }
            return try SS58AddressFactory().address(fromAccountId: account.publicKey.publicKeyToAccountId(), type: prefix)
        }
    }

    static func bitcoinDescriptor(_ account: WalletAccount) throws -> BitcoinKeyDerivation.AccountDescriptor {
        guard account.ecosystem == .bitcoin, account.cryptoType == .ecdsa, let chainCode = account.bitcoinChainCode,
              account.derivationPath == BitcoinKeyDerivation.Network.mainnet.accountPath
        else { throw WalletError.unsupportedChain }
        return try BitcoinKeyDerivation.AccountDescriptor(network: .mainnet, publicKey: account.publicKey, chainCode: chainCode)
    }

    static func validate(_ address: String, on chain: Catalog.Network) -> RecipientValidation {
        if address.isEmpty {
            return .empty
        }
        if let network = chain.ton {
            return TonNode.validate(address, network: network)
        }
        if let deployment = chain.iroha {
            if deployment.accepts(address: address) { return .valid(normalized: address) }
            if deployment.isFromOtherDataModel(address), let reason = deployment.recipientProblem(address) {
                return .invalid(reason: reason)
            }
            return .wrongNetwork(reason: "Use an address formatted for " + chain.name + ".")
        }
        if chain.ecosystem == .solana {
            return SolanaWire.decode(address) == nil ? .invalid(reason: "Enter a valid Solana address.") : .valid(normalized: address)
        }
        do {
            if chain.evmID != nil {
                return try .valid(normalized: checksum(decodeEthereum(address)))
            }
            let decoded = try decodeSS58(address)
            guard decoded.prefix == chain.prefix
            else { return .wrongNetwork(reason: "Use an address formatted for " + chain.name + ".") }
            return .valid(normalized: address)
        } catch { return .invalid(reason: "The address or its checksum is invalid.") }
    }
}
