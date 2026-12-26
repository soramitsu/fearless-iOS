import CryptoKit
import Foundation
import TonSwift
import WalletCore

/// The same BIP39 V4R2 account as the other Fearless universal wallets.
struct TonWebsiteIdentity {
    let account: TonWebsiteAccount
    private let key: Curve25519.Signing.PrivateKey
    private let address: TonSwift.Address

    init(secret: WalletSecret) throws {
        key = try secret.universalWalletKey(children: [44, 607, 0, 0, 0])
        let publicKey = key.publicKey.rawRepresentation
        let contract = WalletV4R2(publicKey: publicKey)
        address = try contract.address()
        let builder = Builder()
        try contract.stateInit.storeTo(builder: builder)
        account = try TonWebsiteAccount(rawAddress: address.toRaw(), displayAddress: address.toString(bounceable: false),
                                        testnetDisplayAddress: address.toString(testOnly: true, bounceable: false),
                                        publicKey: publicKey.map { String(format: "%02x", $0) }.joined(),
                                        stateInit: builder.endCell().toBoc().base64EncodedString())
    }

    func signProof(address reviewed: String, domain: String, payload: String, timestamp: UInt64) throws -> Data {
        guard account.rawAddress == reviewed, !domain.isEmpty, domain.utf8.count <= 512,
              !payload.isEmpty, payload.utf8.count <= 1024 else {
            throw WalletError.transferRejected("The TON sign-in request does not match the reviewed account or website.")
        }
        var workchain = Int32(address.workchain).bigEndian
        var length = UInt32(domain.utf8.count).littleEndian
        var time = timestamp.littleEndian
        var message = Data("ton-proof-item-v2/".utf8)
        withUnsafeBytes(of: &workchain) { message.append(contentsOf: $0) }
        message.append(address.hash)
        withUnsafeBytes(of: &length) { message.append(contentsOf: $0) }
        message.append(Data(domain.utf8))
        withUnsafeBytes(of: &time) { message.append(contentsOf: $0) }
        message.append(Data(payload.utf8))
        let digest = SHA256.hash(data: Data([0xff, 0xff]) + Data("ton-connect".utf8) + SHA256.hash(data: message))
        return try key.signature(for: Data(digest))
    }
}
