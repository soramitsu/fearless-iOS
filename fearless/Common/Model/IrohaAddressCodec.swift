import CryptoKit
import Foundation

/// Single-key Nexus suites shared by Taira and Minamoto. The raw values match Torii.
public enum NexusKeyAlgorithm: String, CaseIterable, Codable, Sendable {
    case ed25519
    case secp256k1
    case mlDSA65 = "ml-dsa"
    case mlDSA87 = "ml-dsa-87"

    public var title: String {
        switch self {
        case .ed25519: return "Ed25519"
        case .secp256k1: return "secp256k1"
        case .mlDSA65: return "ML-DSA-65"
        case .mlDSA87: return "ML-DSA-87"
        }
    }

    public var explanation: String {
        switch self {
        case .ed25519:
            return "Default for existing wallets. Short addresses, 64-byte signatures and IrohaConnect support. No quantum resistance."
        case .secp256k1:
            return "Compact 64-byte ECDSA signatures for compatible tools. No quantum resistance. This app cannot send or use IrohaConnect with this key."
        case .mlDSA65:
            return "Post-quantum, NIST category 3. Long addresses and 3,309-byte signatures. Smaller than ML-DSA-87."
        case .mlDSA87:
            return "Higher post-quantum security target, NIST category 5. The longest addresses and 4,627-byte signatures."
        }
    }

    public static let recoveryNote = "Taira and Minamoto share this key. Save your choice with your recovery phrase. Another algorithm opens different addresses and leaves existing funds in place."
    public static let localWarning = "Local key only. Taira and Minamoto do not currently accept ML-DSA signatures. Do not deposit funds."
    public var isPostQuantum: Bool { self == .mlDSA65 || self == .mlDSA87 }
    public var available: Bool {
        if #available(iOS 26, macOS 26, *) { return true }
        return !isPostQuantum
    }

    var curve: UInt8 {
        switch self {
        case .ed25519: return 1
        case .secp256k1: return 4
        case .mlDSA65: return 2
        case .mlDSA87: return 16
        }
    }

    var keyLength: Int {
        switch self {
        case .ed25519: return 32
        case .secp256k1: return 33
        case .mlDSA65: return 1952
        case .mlDSA87: return 2592
        }
    }

    /// The suite's number on the wire. It differs from the curve number in an address.
    var wireTag: UInt8 {
        switch self {
        case .ed25519: return 0
        case .secp256k1: return 1
        case .mlDSA65: return 4
        case .mlDSA87: return 11
        }
    }

    var signatureLength: Int {
        switch self {
        case .ed25519, .secp256k1: return 64
        case .mlDSA65: return 3309
        case .mlDSA87: return 4627
        }
    }

    public init?(publicKey: Data) {
        guard let suite = Self.allCases.first(where: { $0.keyLength == publicKey.count }),
              suite != .secp256k1 || publicKey.first == 2 || publicKey.first == 3,
              !suite.isPostQuantum || publicKey.contains(where: { $0 != 0 }) else { return nil }
        self = suite
    }

    /// The suite an address names. A shared account and a suite this wallet cannot use have none.
    public static func forAddress(_ address: String) -> Self? {
        (try? IrohaAddressCodec.parse(address))?.algorithm
    }

    /// Iroha SDK deterministic expansion, followed by FIPS 204 key generation.
    /// The seed is never written to the public account model.
    public func postQuantumKey(childSeed: Data) throws -> (seed: Data, publicKey: Data) {
        guard #available(iOS 26, macOS 26, *), isPostQuantum,
              childSeed.count == 32, childSeed.contains(where: { $0 != 0 }) else {
            throw IrohaAddressError(code: .unknownCurve)
        }
        let secret = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: childSeed),
            salt: Data("iroha:ml-dsa:keygen:v1".utf8),
            info: Data("iroha:\(rawValue):fips204:keypair".utf8),
            outputByteCount: 32
        )
        let seed = secret.withUnsafeBytes { Data($0) }
        if self == .mlDSA65 {
            return try (seed, MLDSA65.PrivateKey(seedRepresentation: seed, publicKey: nil).publicKey.rawRepresentation)
        }
        return try (seed, MLDSA87.PrivateKey(seedRepresentation: seed, publicKey: nil).publicKey.rawRepresentation)
    }
}

enum IrohaNetworkKind: String, Equatable {
    case taira
    case nexus
    case dev
    case custom
}

enum IrohaAddressErrorCode: String, Equatable {
    case invalidLength = "ERR_INVALID_LENGTH"
    case checksumMismatch = "ERR_CHECKSUM_MISMATCH"
    case invalidHexAddress = "ERR_INVALID_HEX_ADDRESS"
    case missingI105Sentinel = "ERR_MISSING_I105_SENTINEL"
    case i105TooShort = "ERR_I105_TOO_SHORT"
    case invalidI105Base = "ERR_INVALID_I105_BASE"
    case invalidI105Char = "ERR_INVALID_I105_CHAR"
    case invalidI105Digit = "ERR_INVALID_I105_DIGIT"
    case unsupportedAddressFormat = "ERR_UNSUPPORTED_ADDRESS_FORMAT"
    case unexpectedNetworkPrefix = "ERR_UNEXPECTED_NETWORK_PREFIX"
    case invalidI105Prefix = "ERR_INVALID_I105_PREFIX"
    case invalidHeaderVersion = "ERR_INVALID_HEADER_VERSION"
    case invalidNormVersion = "ERR_INVALID_NORM_VERSION"
    case unknownAddressClass = "ERR_UNKNOWN_ADDRESS_CLASS"
    case unexpectedExtensionFlag = "ERR_UNEXPECTED_EXTENSION_FLAG"
    case unknownControllerTag = "ERR_UNKNOWN_CONTROLLER_TAG"
    case unknownCurve = "ERR_UNKNOWN_CURVE"
    case unexpectedTrailingBytes = "ERR_UNEXPECTED_TRAILING_BYTES"
    case invalidCurveByte = "ERR_INVALID_CURVE_BYTE"
    case decodeResourceLimit = "ERR_DECODE_RESOURCE_LIMIT"
    case unknownDataModel = "ERR_UNKNOWN_DATA_MODEL"
}

struct IrohaAddressError: Error, Equatable {
    let code: IrohaAddressErrorCode
}

enum IrohaAccountClass: Int, Equatable {
    case single
    case multisig
    case `protocol`
}

/// How a well-formed address of a network relates to the network's present data model.
enum IrohaAddressFormat: Equatable {
    case current
    /// Written before the ledger moved to a newer data model. The same key has another address now.
    case retired
    /// Written for a data model that the ledger has not moved to yet.
    case newer
}

struct IrohaAddressDetails: Equatable {
    let chainDiscriminant: Int
    let network: IrohaNetworkKind
    let canonicalHex: String
    var dataModel = IrohaDataModel.keyed
    var accountClass = IrohaAccountClass.single
    /// The suite named by the account ID. Nil for a shared account and for a suite this wallet cannot use.
    var algorithm: NexusKeyAlgorithm? = .ed25519
    /// Nil on data model 5: an ID is a digest, so its key can only be checked with `accountHasKey`.
    let publicKeyHex: String?
    let i105: String
    /// The account ID in bytes, as a transaction to this address needs it.
    var accountID: Data { Data((try? IrohaAddressCodec.normalizeHexBytes(canonicalHex)) ?? []) }
}

/// Why a payment to an address is refused. An address of the network's other data model is never converted: only its
/// owner can say which account they use now.
enum IrohaRecipientProblem: Equatable {
    case invalid
    case retired
    case newer
    /// A shared account, or a key suite this wallet cannot pay.
    case unsupported

    static func find(in address: String, chainDiscriminant: Int) -> Self? {
        guard let account = try? IrohaAddressCodec.parse(address, expectedDiscriminant: chainDiscriminant) else {
            switch IrohaAddressCodec.format(of: address, chainDiscriminant: chainDiscriminant) {
            case .retired: return .retired
            case .newer: return .newer
            case .current, nil: return .invalid
            }
        }
        return account.accountClass == .single && account.algorithm == .ed25519 ? nil : .unsupported
    }

    var reason: String {
        switch self {
        case .invalid: return "Iroha recipient address is invalid"
        case .retired: return "This address is from before the network update. Ask the recipient for their new address."
        case .newer: return "This address needs a newer version of Fearless. Update the app and try again."
        case .unsupported: return "Use an Ed25519 address for this network."
        }
    }
}

enum IrohaAddressCodec {
    static let tairaDiscriminant = 369
    static let nexusDiscriminant = 753
    static let devDiscriminant = 0

    private static let i105DiscriminantMax = 0x3FFF
    private static let i105SentinelSora = "sora"
    private static let i105SentinelTest = "test"
    private static let i105SentinelDev = "dev"
    private static let i105SentinelFallbackPrefix = "n"
    private static let i105ChecksumLength = 6
    private static let i105Base = 105
    private static let bech32mConst: UInt32 = 0x2BC8_30A3
    private static let i105Hrp = "snx"
    private static let controllerSingleKeyTag: UInt8 = 0x00
    private static let extendedSingleKeyTag: UInt8 = 0x02
    /// The bound of the reference decoder. Longer text is refused before any work is done on it.
    private static let i105MaxPayloadSymbols = 16384
    private static let base58Alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
    private static let irohaPoemKanaHalfwidth: [Character] = [
        "\u{ff72}",
        "\u{ff9b}",
        "\u{ff8a}",
        "\u{ff86}",
        "\u{ff8e}",
        "\u{ff8d}",
        "\u{ff84}",
        "\u{ff81}",
        "\u{ff98}",
        "\u{ff87}",
        "\u{ff99}",
        "\u{ff66}",
        "\u{ff9c}",
        "\u{ff76}",
        "\u{ff96}",
        "\u{ff80}",
        "\u{ff9a}",
        "\u{ff7f}",
        "\u{ff82}",
        "\u{ff88}",
        "\u{ff85}",
        "\u{ff97}",
        "\u{ff91}",
        "\u{ff73}",
        "\u{30f0}",
        "\u{ff89}",
        "\u{ff75}",
        "\u{ff78}",
        "\u{ff94}",
        "\u{ff8f}",
        "\u{ff79}",
        "\u{ff8c}",
        "\u{ff7a}",
        "\u{ff74}",
        "\u{ff83}",
        "\u{ff71}",
        "\u{ff7b}",
        "\u{ff77}",
        "\u{ff95}",
        "\u{ff92}",
        "\u{ff90}",
        "\u{ff7c}",
        "\u{30f1}",
        "\u{ff8b}",
        "\u{ff93}",
        "\u{ff7e}",
        "\u{ff7d}"
    ]
    private static let bech32Generators: [UInt32] = [0x3B6A_57B2, 0x2650_8E6D, 0x1EA1_19FA, 0x3D42_33DD, 0x2A14_62B3]

    private static var i105Alphabet: [Character] {
        base58Alphabet + irohaPoemKanaHalfwidth
    }

    private static var i105DigitTable: [Character: Int] {
        Dictionary(uniqueKeysWithValues: i105Alphabet.enumerated().map { ($0.element, $0.offset) })
    }

    /// The data model of a network this wallet pins. Any other network has none, and its caller must name one.
    static func dataModel(chainDiscriminant: Int) -> IrohaDataModel? {
        IrohaPinnedLedger.ledger(prefix: chainDiscriminant)?.dataModel
    }

    static func canonicalHex(publicKeyHex: String, dataModel: IrohaDataModel) throws -> String {
        let keyed = try publicKeyToCanonicalBytes(publicKeyHex: publicKeyHex)
        return dataModel == .keyed ? keyed.hexString() : [UInt8](IrohaAccountID.single(keyed: Data(keyed))).hexString()
    }

    /// `dataModel` is needed only for a network this wallet does not pin.
    static func encode(publicKeyHex: String, chainDiscriminant: Int, dataModel: IrohaDataModel? = nil) throws -> String {
        let discriminant = try resolveDiscriminant(chainDiscriminant)
        return try encodeCanonicalHex(
            canonicalHex(publicKeyHex: publicKeyHex, dataModel: requireDataModel(discriminant, dataModel)),
            chainDiscriminant: discriminant
        )
    }

    static func encodeCanonicalHex(_ canonicalHex: String, chainDiscriminant: Int) throws -> String {
        try encodeI105Literal(
            chainDiscriminant: resolveDiscriminant(chainDiscriminant),
            canonicalBytes: normalizeHexBytes(canonicalHex)
        )
    }

    /// Reads an address in the present format of its network. The network's other format is refused with
    /// `ERR_INVALID_NORM_VERSION`; see `format(of:chainDiscriminant:)`.
    static func parse(
        _ address: String, expectedDiscriminant: Int? = nil, dataModel: IrohaDataModel? = nil
    ) throws -> IrohaAddressDetails {
        if address.isEmpty || address.trimmingCharacters(in: .whitespacesAndNewlines) != address {
            throw IrohaAddressError(code: .unsupportedAddressFormat)
        }
        if address.hasPrefix("0x") || address.hasPrefix("0X") {
            throw IrohaAddressError(code: .unsupportedAddressFormat)
        }

        let decoded = try decodeI105Literal(address)
        let expected = try expectedDiscriminant.map(resolveDiscriminant)

        if let expected, decoded.chainDiscriminant != expected {
            throw IrohaAddressError(code: .unexpectedNetworkPrefix)
        }

        let dataModel = try requireDataModel(decoded.chainDiscriminant, dataModel)
        var publicKeyHex: String?
        var accountClass = IrohaAccountClass.single
        let algorithm: NexusKeyAlgorithm?
        switch dataModel {
        case .keyed:
            (algorithm, publicKeyHex) = try decodeCanonicalSingleKey(decoded.canonicalBytes)
        case .committed:
            (accountClass, algorithm) = try parseAccountID(decoded.canonicalBytes)
        }
        let i105 = try encodeI105Literal(
            chainDiscriminant: decoded.chainDiscriminant,
            canonicalBytes: decoded.canonicalBytes
        )

        if i105 != address {
            throw IrohaAddressError(code: .unsupportedAddressFormat)
        }

        return IrohaAddressDetails(
            chainDiscriminant: decoded.chainDiscriminant,
            network: networkFromDiscriminant(decoded.chainDiscriminant),
            canonicalHex: decoded.canonicalBytes.hexString(),
            dataModel: dataModel,
            accountClass: accountClass,
            algorithm: algorithm,
            publicKeyHex: publicKeyHex,
            i105: i105
        )
    }

    /// Reads an account ID of data model 5. It names only its class and, for a single key, its curve.
    static func parseAccountID(_ id: [UInt8]) throws -> (accountClass: IrohaAccountClass, algorithm: NexusKeyAlgorithm?) {
        guard let header = id.first else { throw IrohaAddressError(code: .invalidLength) }
        if header & 1 == 1 { throw IrohaAddressError(code: .unexpectedExtensionFlag) }
        guard let accountClass = IrohaAccountClass(rawValue: Int((header >> 3) & 0b11)) else {
            throw IrohaAddressError(code: .unknownAddressClass)
        }
        if header >> 5 != 0 { throw IrohaAddressError(code: .invalidHeaderVersion) }
        if (header >> 1) & 0b11 != 2 { throw IrohaAddressError(code: .invalidNormVersion) }
        guard id.count == IrohaAccountID.byteCount else { throw IrohaAddressError(code: .invalidLength) }
        // Only a single key names its curve. A curve this wallet does not know is still an account that can be shown.
        guard (accountClass == .single) == (id[1] != 0) else { throw IrohaAddressError(code: .invalidCurveByte) }
        return (accountClass, NexusKeyAlgorithm.allCases.first { $0.curve == id[1] })
    }

    /// Reads the canonical hex form of an account ID of data model 5: `0x` and lowercase digits, nothing else.
    static func parseAccountIDHex(_ hex: String) throws -> (accountClass: IrohaAccountClass, algorithm: NexusKeyAlgorithm?) {
        guard hex.range(of: "^0x([0-9a-f]{2})*$", options: .regularExpression) != nil, !hex.hasSuffix("\n") else {
            throw IrohaAddressError(code: .invalidHexAddress)
        }
        return try parseAccountID(hex.utf8.count == 2 ? [] : normalizeHexBytes(hex))
    }

    static func isValid(_ address: String, expectedDiscriminant: Int? = nil) -> Bool {
        (try? parse(address, expectedDiscriminant: expectedDiscriminant)) != nil
    }

    static func networkKind(_ address: String) -> IrohaNetworkKind? {
        (try? parse(address))?.network
    }

    /// Whether this key controls the account. The address is computed again from the key and compared.
    static func accountHasKey(_ address: String, publicKeyHex: String, chainDiscriminant: Int) -> Bool {
        guard let own = try? encode(publicKeyHex: publicKeyHex, chainDiscriminant: chainDiscriminant) else { return false }
        return own == (try? parse(address, expectedDiscriminant: chainDiscriminant))?.i105
    }

    /// Nil for text that is no address of this network in either format, and for a network this wallet does not pin.
    static func format(of address: String, chainDiscriminant: Int) -> IrohaAddressFormat? {
        guard let present = dataModel(chainDiscriminant: chainDiscriminant) else { return nil }
        if isValid(address, expectedDiscriminant: chainDiscriminant) { return .current }
        let other: IrohaDataModel = present == .committed ? .keyed : .committed
        guard (try? parse(address, expectedDiscriminant: chainDiscriminant, dataModel: other)) != nil else { return nil }
        return present == .committed ? .retired : .newer
    }

    /// The address that names the same account on data model 5, whichever format this one has. Two addresses of one
    /// network with the same value belong to one key. Nil for text that is no address.
    static func committedAddress(_ address: String) -> String? {
        if let current = try? parse(address, dataModel: .committed) { return current.i105 }
        guard let keyed = try? parse(address, dataModel: .keyed), let bytes = try? normalizeHexBytes(keyed.canonicalHex) else {
            return nil
        }
        return try? encodeI105Literal(
            chainDiscriminant: keyed.chainDiscriminant, canonicalBytes: [UInt8](IrohaAccountID.single(keyed: Data(bytes)))
        )
    }

    /// The address this key had on the network before the ledger moved to data model 5.
    static func retiredAddress(publicKeyHex: String, chainDiscriminant: Int) -> String? {
        guard dataModel(chainDiscriminant: chainDiscriminant) == .committed else { return nil }
        return try? encode(publicKeyHex: publicKeyHex, chainDiscriminant: chainDiscriminant, dataModel: .keyed)
    }

    private static func requireDataModel(_ discriminant: Int, _ dataModel: IrohaDataModel?) throws -> IrohaDataModel {
        guard let dataModel = dataModel ?? self.dataModel(chainDiscriminant: discriminant) else {
            throw IrohaAddressError(code: .unknownDataModel)
        }
        return dataModel
    }

    private static func resolveDiscriminant(_ chainDiscriminant: Int) throws -> Int {
        guard (0 ... i105DiscriminantMax).contains(chainDiscriminant) else {
            throw IrohaAddressError(code: .invalidI105Prefix)
        }

        return chainDiscriminant
    }

    private static func networkFromDiscriminant(_ discriminant: Int) -> IrohaNetworkKind {
        switch discriminant {
        case tairaDiscriminant:
            return .taira
        case nexusDiscriminant:
            return .nexus
        case devDiscriminant:
            return .dev
        default:
            return .custom
        }
    }

    private static func sentinelForDiscriminant(_ discriminant: Int) -> String {
        switch discriminant {
        case nexusDiscriminant:
            return i105SentinelSora
        case tairaDiscriminant:
            return i105SentinelTest
        case devDiscriminant:
            return i105SentinelDev
        default:
            return "\(i105SentinelFallbackPrefix)\(discriminant)"
        }
    }

    private static func discriminantFromSentinel(_ input: String) -> Int? {
        if input.hasPrefix(i105SentinelSora) {
            return nexusDiscriminant
        }
        if input.hasPrefix(i105SentinelTest) {
            return tairaDiscriminant
        }
        if input.hasPrefix(i105SentinelDev) {
            return devDiscriminant
        }
        guard input.hasPrefix(i105SentinelFallbackPrefix) else {
            return nil
        }

        let digits = input.dropFirst().prefix(5).prefix { isAsciiDigit($0) }
        guard !digits.isEmpty, let discriminant = Int(String(digits)), discriminant <= i105DiscriminantMax else {
            return nil
        }

        return discriminant
    }

    private static func encodeI105Literal(chainDiscriminant: Int, canonicalBytes: [UInt8]) throws -> String {
        let digits = try encodeBaseN(bytes: canonicalBytes, base: i105Base)
        let checksum = i105ChecksumDigits(canonicalBytes)

        return try (
            [sentinelForDiscriminant(chainDiscriminant)] + (digits + checksum)
                .map { String(try i105DigitSymbol($0)) }
        )
        .joined()
    }

    private static func decodeI105Literal(_ input: String) throws -> (chainDiscriminant: Int, canonicalBytes: [UInt8]) {
        guard let discriminant = discriminantFromSentinel(input) else {
            throw IrohaAddressError(code: .missingI105Sentinel)
        }

        let sentinel = sentinelForDiscriminant(discriminant)
        guard input.hasPrefix(sentinel) else {
            throw IrohaAddressError(code: .unsupportedAddressFormat)
        }

        return (discriminant, try decodeI105Payload(String(input.dropFirst(sentinel.count))))
    }

    private static func decodeI105Payload(_ payload: String) throws -> [UInt8] {
        let length = payload.unicodeScalars.count
        if length > i105MaxPayloadSymbols { throw IrohaAddressError(code: .decodeResourceLimit) }
        // The longest address this wallet reads is an ML-DSA-87 key on data model 4.
        if length > 3116 { throw IrohaAddressError(code: .invalidLength) }
        let table = i105DigitTable
        let digits = try payload.map { character in
            guard let digit = table[character] else {
                throw IrohaAddressError(code: .invalidI105Char)
            }

            return digit
        }

        guard digits.count > i105ChecksumLength else {
            throw IrohaAddressError(code: .i105TooShort)
        }

        let splitAt = digits.count - i105ChecksumLength
        let canonicalBytes = try decodeBaseN(digits: Array(digits[..<splitAt]), base: i105Base)
        let expected = i105ChecksumDigits(canonicalBytes)

        guard Array(digits[splitAt...]) == expected else {
            throw IrohaAddressError(code: .checksumMismatch)
        }

        return canonicalBytes
    }

    private static func i105DigitSymbol(_ digit: Int) throws -> Character {
        guard i105Alphabet.indices.contains(digit) else {
            throw IrohaAddressError(code: .invalidI105Digit)
        }

        return i105Alphabet[digit]
    }

    private static func decodeCanonicalSingleKey(_ canonicalBytes: [UInt8]) throws -> (NexusKeyAlgorithm, String) {
        guard let header = canonicalBytes.first else {
            throw IrohaAddressError(code: .invalidLength)
        }

        let version = header >> 5
        let classBits = (header >> 3) & 0b11
        let normVersion = (header >> 1) & 0b11
        let extFlag = (header & 1) == 1

        if extFlag {
            throw IrohaAddressError(code: .unexpectedExtensionFlag)
        }
        if version != 0 {
            throw IrohaAddressError(code: .invalidHeaderVersion)
        }
        if normVersion != 1 {
            throw IrohaAddressError(code: .invalidNormVersion)
        }
        if classBits != 0 {
            throw IrohaAddressError(code: .unknownAddressClass)
        }
        guard canonicalBytes.count >= 4 else {
            throw IrohaAddressError(code: .invalidLength)
        }

        let tag = canonicalBytes[1]
        let curve = canonicalBytes[2]
        guard tag == controllerSingleKeyTag || tag == extendedSingleKeyTag else {
            throw IrohaAddressError(code: .unknownControllerTag)
        }
        guard let algorithm = NexusKeyAlgorithm.allCases.first(where: { $0.curve == curve }),
              algorithm.isPostQuantum == (tag == extendedSingleKeyTag) else {
            throw IrohaAddressError(code: .unknownCurve)
        }
        let offset = algorithm.isPostQuantum ? 5 : 4
        guard canonicalBytes.count >= offset else { throw IrohaAddressError(code: .invalidLength) }
        let length = algorithm.isPostQuantum ? Int(canonicalBytes[3]) * 256 + Int(canonicalBytes[4]) : Int(canonicalBytes[3])
        guard length == algorithm.keyLength, canonicalBytes.count >= offset + length else {
            throw IrohaAddressError(code: .invalidLength)
        }
        guard canonicalBytes.count == offset + length else { throw IrohaAddressError(code: .unexpectedTrailingBytes) }
        let key = Array(canonicalBytes.dropFirst(offset))
        guard NexusKeyAlgorithm(publicKey: Data(key)) == algorithm else { throw IrohaAddressError(code: .invalidLength) }
        return (algorithm, String(key.hexString().dropFirst(2)))
    }

    private static func publicKeyToCanonicalBytes(publicKeyHex: String) throws -> [UInt8] {
        guard publicKeyHex.utf8.count <= 5186 else { throw IrohaAddressError(code: .invalidLength) }
        let key = try normalizeHexBytes(publicKeyHex)
        guard let algorithm = NexusKeyAlgorithm(publicKey: Data(key)) else { throw IrohaAddressError(code: .invalidLength) }
        if algorithm.isPostQuantum {
            return [0x02, extendedSingleKeyTag, algorithm.curve, UInt8(key.count >> 8), UInt8(key.count & 255)] + key
        }
        return [0x02, controllerSingleKeyTag, algorithm.curve, UInt8(key.count)] + key
    }

    fileprivate static func normalizeHexBytes(_ value: String, expectedBytes: Int? = nil) throws -> [UInt8] {
        let hex = value.hasPrefix("0x") || value.hasPrefix("0X") ? String(value.dropFirst(2)) : value

        guard !hex.isEmpty, hex.count % 2 == 0,
              hex.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil else {
            throw IrohaAddressError(code: .invalidHexAddress)
        }
        if let expectedBytes, hex.count != expectedBytes * 2 {
            throw IrohaAddressError(code: .invalidLength)
        }

        var result: [UInt8] = []
        var index = hex.startIndex

        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(String(hex[index ..< next]), radix: 16) else {
                throw IrohaAddressError(code: .invalidHexAddress)
            }

            result.append(byte)
            index = next
        }

        return result
    }

    private static func isAsciiDigit(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && character.unicodeScalars.first
            .map { (48 ... 57).contains(Int($0.value)) } == true
    }
}

// MARK: - Base conversion and checksum primitives

extension IrohaAddressCodec {
    private static func encodeBaseN(bytes: [UInt8], base: Int) throws -> [Int] {
        guard base >= 2 else {
            throw IrohaAddressError(code: .invalidI105Base)
        }
        guard !bytes.isEmpty else {
            return [0]
        }

        var value = bytes.map(Int.init)
        let leadingZeros = value.prefix { $0 == 0 }.count
        var digits: [Int] = []
        var start = leadingZeros

        while start < value.count {
            var remainder = 0

            for index in start ..< value.count {
                let accumulator = (remainder << 8) | value[index]
                value[index] = accumulator / base
                remainder = accumulator % base
            }

            digits.append(remainder)

            while start < value.count, value[start] == 0 {
                start += 1
            }
        }

        digits.append(contentsOf: Array(repeating: 0, count: leadingZeros))
        if digits.isEmpty {
            digits.append(0)
        }

        return Array(digits.reversed())
    }

    private static func decodeBaseN(digits: [Int], base: Int) throws -> [UInt8] {
        guard base >= 2 else {
            throw IrohaAddressError(code: .invalidI105Base)
        }
        guard !digits.isEmpty else {
            throw IrohaAddressError(code: .invalidLength)
        }

        var value = digits
        let leadingZeros = value.prefix { $0 == 0 }.count
        var bytes: [Int] = []
        var start = leadingZeros

        while start < value.count {
            var remainder = 0

            for index in start ..< value.count {
                let digit = value[index]
                guard digit < base else {
                    throw IrohaAddressError(code: .invalidI105Digit)
                }

                let accumulator = remainder * base + digit
                value[index] = accumulator / 256
                remainder = accumulator % 256
            }

            bytes.append(remainder)

            while start < value.count, value[start] == 0 {
                start += 1
            }
        }

        bytes.append(contentsOf: Array(repeating: 0, count: leadingZeros))
        return bytes.reversed().map(UInt8.init)
    }

    private static func i105ChecksumDigits(_ canonicalBytes: [UInt8]) -> [Int] {
        let data = convertToBase32(canonicalBytes)
        let values = expandHrp(i105Hrp) + data + Array(repeating: 0, count: i105ChecksumLength)
        let polymod = bech32Polymod(values) ^ bech32mConst

        return (0 ..< i105ChecksumLength).map { index in
            Int((polymod >> UInt32(5 * (i105ChecksumLength - 1 - index))) & 0x1F)
        }
    }

    private static func convertToBase32(_ bytes: [UInt8]) -> [Int] {
        var accumulator = 0
        var bits = 0
        var result: [Int] = []

        for byte in bytes {
            accumulator = ((accumulator << 8) | Int(byte)) & 0xFFF
            bits += 8

            while bits >= 5 {
                bits -= 5
                result.append((accumulator >> bits) & 0x1F)
            }
        }

        if bits > 0 {
            result.append((accumulator << (5 - bits)) & 0x1F)
        }

        return result
    }

    private static func bech32Polymod(_ values: [Int]) -> UInt32 {
        var checksum: UInt32 = 1

        for value in values {
            let top = checksum >> 25
            checksum = ((checksum & 0x1FFFFFF) << 5) ^ UInt32(value)

            for (index, generator) in bech32Generators.enumerated() where ((top >> UInt32(index)) & 1) == 1 {
                checksum ^= generator
            }
        }

        return checksum
    }

    private static func expandHrp(_ hrp: String) -> [Int] {
        hrp.utf8.map { Int($0 >> 5) } + [0] + hrp.utf8.map { Int($0 & 31) }
    }
}

private extension Array where Element == UInt8 {
    func hexString() -> String {
        "0x" + map { String(format: "%02x", $0) }.joined()
    }
}
