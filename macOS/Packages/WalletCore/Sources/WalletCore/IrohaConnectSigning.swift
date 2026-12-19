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

    public func accountKey(address: String) throws -> Data {
        let key = try IrohaAddressCodec.parse(address, expectedDiscriminant: addressPrefix).publicKeyHex
        guard key.count == 64 else { throw IrohaTransactionReviewError.accountMismatch }
        let bytes = Data(stride(from: 0, to: key.count, by: 2).compactMap { UInt8(key.dropFirst($0).prefix(2), radix: 16) })
        guard bytes.count == 32, try accountAddress(publicKey: bytes) == address else {
            throw IrohaTransactionReviewError.accountMismatch
        }
        return bytes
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
    private let walletPublicKey: Data
    private let permissionsHash: Data
    private let relayHash: Data

    public init(network: IrohaConnectNetwork = .taira, networkID: Data, constraintsHash: Data, sessionID: Data, appPublicKey: Data,
                walletPublicKey: Data, permissionsHash: Data, relayHash: Data) {
        self.network = network
        self.networkID = networkID
        self.constraintsHash = constraintsHash
        self.sessionID = sessionID
        self.appPublicKey = appPublicKey
        self.walletPublicKey = walletPublicKey
        self.permissionsHash = permissionsHash
        self.relayHash = relayHash
    }

    public func preimage(accountID: String) throws -> Data {
        guard !accountID.isEmpty, accountID.utf8.count <= 512,
              [networkID, constraintsHash, sessionID, appPublicKey, walletPublicKey, permissionsHash, relayHash]
                .allSatisfy({ $0.count == 32 }) else {
            throw IrohaConnectionApprovalError.invalidChallenge
        }

        // Connect v1 signs tagged fields, each prefixed by its little-endian byte length.
        let fields = [
            ("domain", Data("iroha-connect|approve|v1".utf8)), ("network_id", networkID),
            ("constraints", constraintsHash), ("sid", sessionID), ("app_pk", appPublicKey),
            ("wallet_pk", walletPublicKey), ("account_id", Data(accountID.utf8)),
            ("permissions", permissionsHash), ("relay_auth", relayHash)
        ]
        var result = Data()
        for (tag, value) in fields {
            withUnsafeBytes(of: UInt16(tag.utf8.count).littleEndian) { result.append(contentsOf: $0) }
            result.append(contentsOf: tag.utf8)
            withUnsafeBytes(of: UInt64(value.count).littleEndian) { result.append(contentsOf: $0) }
            result.append(value)
        }
        return result
    }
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
