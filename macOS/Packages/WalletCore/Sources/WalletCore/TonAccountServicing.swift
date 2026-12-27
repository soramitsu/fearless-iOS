import Foundation

public enum TonNetwork: String, Codable, CaseIterable, Sendable {
    case mainnet = "-239"
    case testnet = "-3"

    public var chainID: ChainID {
        switch self {
        case .mainnet: "ton:mainnet"
        case .testnet: "ton:testnet"
        }
    }

    public var displayName: String {
        switch self {
        case .mainnet: "Mainnet"
        case .testnet: "Testnet"
        }
    }

    /// How wallets write an account of workchain 0: a tag for "do not bounce" and the network, the workchain, the
    /// account and a CRC-16/XMODEM, in base64url.
    func address(accountID: Data) -> String {
        var bytes = Data([self == .testnet ? 0xD1 : 0x51, 0]) + accountID
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        bytes += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        return bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }
}

public struct TonWebsiteAccount: Sendable {
    public let rawAddress: String
    public let displayAddress: String
    public let testnetDisplayAddress: String
    public let publicKey: String
    public let stateInit: String

    public init(rawAddress: String, displayAddress: String, testnetDisplayAddress: String, publicKey: String, stateInit: String) {
        self.rawAddress = rawAddress
        self.displayAddress = displayAddress
        self.testnetDisplayAddress = testnetDisplayAddress
        self.publicKey = publicKey
        self.stateInit = stateInit
    }

    public func displayAddress(on network: TonNetwork) -> String {
        network == .testnet ? testnetDisplayAddress : displayAddress
    }
}

public struct TonWebsiteTransferReview: Sendable, Equatable {
    public let request: Data
    public let network: TonNetwork
    public let address: String
    public let destination: String
    public let nanoTON: String
    public let bounce: Bool
    public let payload: String?
    public let stateInit: String?
    public let payloadHash: String?
    public let stateInitHash: String?
    public let expires: UInt64
    public let seqno: UInt32
    public private(set) var estimatedFee: UInt64
    public let effects: [String]

    /// Testnet storage rent can tick up between review and signing. Only allow the
    /// small increase shown on the confirmation sheet, with every other field unchanged.
    public var maximumReviewedFee: UInt64 {
        guard network == .testnet else { return estimatedFee }
        return estimatedFee + min(10, UInt64.max - estimatedFee)
    }

    public func permits(_ refreshed: Self) -> Bool {
        guard refreshed.estimatedFee >= estimatedFee, refreshed.estimatedFee <= maximumReviewedFee else { return false }
        var normalized = refreshed
        normalized.estimatedFee = estimatedFee
        return normalized == self
    }

    public init(request: Data, network: TonNetwork, address: String, destination: String, nanoTON: String,
                bounce: Bool, payload: String?, stateInit: String?, payloadHash: String?, stateInitHash: String?, expires: UInt64,
                seqno: UInt32, estimatedFee: UInt64, effects: [String]) {
        self.request = request
        self.network = network
        self.address = address
        self.destination = destination
        self.nanoTON = nanoTON
        self.bounce = bounce
        self.payload = payload
        self.stateInit = stateInit
        self.payloadHash = payloadHash
        self.stateInitHash = stateInitHash
        self.expires = expires
        self.seqno = seqno
        self.estimatedFee = estimatedFee
        self.effects = effects
    }
}

/// A signed message that TonAPI accepted: the bytes the website receives and
/// the hash under which the account's Activity lists it.
public struct TonWebsiteSubmission: Hashable, Sendable {
    public let boc: String
    public let hash: String

    public init(boc: String, hash: String) {
        self.boc = boc
        self.hash = hash
    }
}

public protocol TonAccountServicing: Sendable {
    func reviewTonTransaction(walletID: WalletID, address: String, network: TonNetwork,
                              requestID: String, parameters: String) async throws -> TonWebsiteTransferReview
    func sendTonTransaction(walletID: WalletID, review: TonWebsiteTransferReview, approval: UserApproval) async throws -> TonWebsiteSubmission
    func tonAccount(for id: WalletID) async throws -> TonWebsiteAccount
    func signTonProof(walletID: WalletID, address: String, domain: String, payload: String,
                      timestamp: UInt64, approval: UserApproval) async throws -> Data
}
