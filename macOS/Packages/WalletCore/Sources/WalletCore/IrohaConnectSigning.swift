import CryptoKit
import Foundation

/// Canonical Torii origins and I105 address discriminants supported by the Mac wallet.
public enum IrohaConnectNetwork: String, CaseIterable, Sendable {
    case minamoto = "https://minamoto.sora.org"
    case taira = "https://taira.sora.org"

    /// Minamoto requires independent mainnet release evidence.
    public var walletSendEnabled: Bool { self == .taira }

    public static func allowsWalletSend(on chain: ChainID) -> Bool {
        allCases.first { $0.chainID == chain }?.walletSendEnabled ?? true
    }

    public var chainID: ChainID {
        switch self {
        case .minamoto: "sora:nexus:global"
        case .taira: "fc56984b-2be7-431d-840e-21514d1883f0"
        }
    }

    public func accepts(address: String) -> Bool {
        IrohaAddressCodec.isValid(address, expectedDiscriminant: addressPrefix)
    }

    private var ledger: IrohaPinnedLedger { self == .taira ? .taira : .minamoto }

    /// The only genesis this app connects to or signs for on this network.
    public var genesis: String { ledger.genesis }

    /// What the node must report for the pinned genesis. It decides the account IDs, the transaction and the Connect frames.
    public var dataModelVersion: Int { ledger.dataModel.rawValue }

    /// On data model 5 an account ID is a digest of the key. Nothing can read the key from it, so a transaction and a
    /// Connect approval state the key next to it.
    public var hasCommittedAccounts: Bool { ledger.dataModel == .committed }

    /// The account ID of a payable address, in the bytes a transaction writes. Only an Ed25519 account in the network's
    /// present format has one here.
    public func accountID(address: String) throws -> Data {
        guard recipientProblem(address) == nil else { throw IrohaTransactionReviewError.accountMismatch }
        return try IrohaAddressCodec.parse(address, expectedDiscriminant: addressPrefix).accountID
    }

    /// Why this address cannot be paid, or nil.
    public func recipientProblem(_ address: String) -> String? {
        switch IrohaRecipientProblem.find(in: address, chainDiscriminant: addressPrefix) {
        case nil: nil
        case .invalid: "Use an address formatted for " + displayName + "."
        case .unsupported: "Use an Ed25519 address for " + displayName + "."
        case let problem?: problem.reason
        }
    }

    /// Whether the address was written for the network's other data model.
    public func isFromOtherDataModel(_ address: String) -> Bool {
        switch IrohaAddressCodec.format(of: address, chainDiscriminant: addressPrefix) {
        case .retired, .newer: true
        case .current, nil: false
        }
    }

    /// Whether two addresses of one network belong to the same key, also when one is from before the ledger moved to
    /// data model 5.
    public static func sameAccount(_ left: String, _ right: String) -> Bool {
        guard let account = IrohaAddressCodec.committedAddress(left) else { return false }
        return account == IrohaAddressCodec.committedAddress(right)
    }

    func accountID(publicKey: Data) throws -> Data {
        try IrohaAddressCodec.parse(accountAddress(publicKey: publicKey), expectedDiscriminant: addressPrefix).accountID
    }

    func accountAddress(accountID: Data) throws -> String {
        try IrohaAddressCodec.encodeCanonicalHex(accountID.map { String(format: "%02x", $0) }.joined(),
                                                 chainDiscriminant: addressPrefix)
    }

    public var displayName: String {
        switch self {
        case .minamoto: "Minamoto Mainnet"
        case .taira: "Taira Testnet"
        }
    }

    public func accountAddress(publicKey: Data) throws -> String {
        try IrohaAddressCodec.encode(publicKeyHex: publicKey.map { String(format: "%02x", $0) }.joined(),
                                     chainDiscriminant: addressPrefix)
    }

    public var addressPrefix: Int {
        switch self {
        case .minamoto: 753
        case .taira: 369
        }
    }
}

public enum IrohaConnectionApprovalError: LocalizedError, Equatable {
    case invalidChallenge
    case requiresRecoveryPhrase

    public var errorDescription: String? {
        switch self {
        case .invalidChallenge: "Invalid Iroha Connect approval challenge."
        case .requiresRecoveryPhrase: "Choose a recovery phrase wallet to use Iroha Connect."
        }
    }
}

/// A session-specific proof of account control and the permissions granted by its owner.
public struct IrohaConnectionChallenge: Sendable {
    public let network: IrohaConnectNetwork
    private let networkID: Data
    private let constraintsHash: Data
    private let sessionID: Data
    private let appPublicKey: Data
    private let walletShare: Data
    private let permissionsHash: Data
    private let relayHash: Data

    /// `walletShare` is what the wallet adds to the key agreement: its X25519 public key on data model 4, its ML-KEM-768
    /// ciphertext on data model 5.
    public init(network: IrohaConnectNetwork = .taira, networkID: Data, constraintsHash: Data, sessionID: Data, appPublicKey: Data,
                walletShare: Data, permissionsHash: Data, relayHash: Data) {
        self.network = network
        self.networkID = networkID
        self.constraintsHash = constraintsHash
        self.sessionID = sessionID
        self.appPublicKey = appPublicKey
        self.walletShare = walletShare
        self.permissionsHash = permissionsHash
        self.relayHash = relayHash
    }

    public func preimage(accountID: String, publicKey: Data) throws -> Data {
        let committed = network.hasCommittedAccounts
        guard !accountID.isEmpty, accountID.utf8.count <= 512, publicKey.count == 32,
              appPublicKey.count == (committed ? 1184 : 32), walletShare.count == (committed ? 1088 : 32),
              [networkID, constraintsHash, sessionID, permissionsHash, relayHash].allSatisfy({ $0.count == 32 }) else {
            throw IrohaConnectionApprovalError.invalidChallenge
        }

        // Connect v1 signs tagged fields, each prefixed by its little-endian byte length. Data model 5 adds the name of
        // the key agreement and the account's key, which its address no longer holds.
        var fields = [("domain", Data("iroha-connect|approve|v1".utf8))]
        if committed { fields.append(("kem", Data("ml-kem-768".utf8))) }
        fields += [
            ("network_id", networkID), ("constraints", constraintsHash), ("sid", sessionID), ("app_pk", appPublicKey),
            (committed ? "wallet_ct" : "wallet_pk", walletShare), ("account_id", Data(accountID.utf8))
        ]
        if committed { fields.append(("account_public_key", Self.frame(ed25519: publicKey))) }
        fields += [("permissions", permissionsHash), ("relay_auth", relayHash)]
        var result = Data()
        for (tag, value) in fields {
            withUnsafeBytes(of: UInt16(tag.utf8.count).littleEndian) { result.append(contentsOf: $0) }
            result.append(contentsOf: tag.utf8)
            withUnsafeBytes(of: UInt64(value.count).littleEndian) { result.append(contentsOf: $0) }
            result.append(value)
        }
        return result
    }

    /// The canonical Norito frame of `PublicKey`: a header, then the key with its suite number, 0 for Ed25519. Each byte
    /// follows its length, 1.
    private static func frame(ed25519 key: Data) -> Data {
        let little = { (value: UInt64) in withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let payload = little(UInt64(key.count + 1)) + Data([1, 0]) + Data(key.flatMap { [UInt8(1), $0] })
        let schema = Data(SHA256.hash(data: Data("norito:v1:type-name\0iroha_crypto::PublicKey".utf8))).prefix(16)
        return Data("NRT0".utf8) + Data([0, 0]) + schema + Data([0]) + little(UInt64(payload.count))
            + little(noritoChecksum(payload)) + Data([2]) + payload
    }
}

/// CRC-64/XZ, the checksum in a Norito header.
func noritoChecksum(_ data: Data) -> UInt64 {
    var crc = UInt64.max
    for byte in data {
        crc ^= UInt64(byte)
        for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xc96c5795d7870f42 : 0) }
    }
    return ~crc
}

public struct IrohaConnectionProof: Sendable {
    public let accountID: String
    public let publicKey: Data
    public let signature: Data

    public init(accountID: String, publicKey: Data, signature: Data) {
        self.accountID = accountID
        self.publicKey = publicKey
        self.signature = signature
    }
}

public protocol IrohaConnectSigning: Sendable {
    func approveConnection(walletID: WalletID, approval: UserApproval,
                           challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof
    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data
}
