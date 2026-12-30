import Web3
import XCTest
import CryptoSwift
import secp256k1

struct EthereumTransferEnvelope {
    let typed: Bool
    let fields: [RLPItem]

    init(hex: String) throws {
        let raw = try EthereumData(ethereumValue: .string(hex)).bytes
        typed = raw.first == 2
        fields = try XCTUnwrap(RLPDecoder().decode(typed ? Array(raw.dropFirst()) : raw).array)
        guard fields.count == (typed ? 12 : 9) else {
            throw EthereumTransferProbeError.rpc("Malformed signed envelope")
        }
    }

    func number(_ index: Int) throws -> BigUInt {
        try XCTUnwrap(fields[index].bigUInt)
    }

    func bytes(_ index: Int) throws -> [UInt8] {
        try XCTUnwrap(fields[index].bytes)
    }

    var nonce: BigUInt? {
        fields[typed ? 1 : 0].bigUInt
    }

    var gasLimit: BigUInt? {
        fields[typed ? 4 : 2].bigUInt
    }

    var value: BigUInt? {
        fields[typed ? 6 : 4].bigUInt
    }

    var data: [UInt8]? {
        fields[typed ? 7 : 5].bytes
    }

    func destination() throws -> String {
        try EthereumAddress(rawAddress: bytes(typed ? 5 : 3)).hex(eip55: false)
    }

    func chainId() throws -> BigUInt {
        if typed {
            return try number(0)
        }
        let value = try number(6)
        guard value >= 35 else { throw EthereumTransferProbeError.rpc("Unprotected legacy envelope") }
        return (value - 35) / 2
    }

    func signer() throws -> String {
        let payload = try signingPayload()
        let message = payload.message
        let recovery = payload.recovery
        let signatureOffset = payload.signatureOffset
        guard recovery == 0 || recovery == 1 else {
            throw EthereumTransferProbeError.rpc("Invalid transaction recovery parity")
        }
        let signatureR = try bytes(signatureOffset)
        let signatureS = try bytes(signatureOffset + 1)
        guard !signatureR.isEmpty, !signatureS.isEmpty, signatureR.count <= 32, signatureS.count <= 32 else {
            throw EthereumTransferProbeError.rpc("Invalid transaction signature width")
        }
        var compact = Array(repeating: UInt8(0), count: 32 - signatureR.count) + signatureR +
            Array(repeating: UInt8(0), count: 32 - signatureS.count) + signatureS
        guard let context = secp256k1_context_create(UInt32(SECP256K1_CONTEXT_VERIFY)) else {
            throw EthereumTransferProbeError.rpc("Recovery context unavailable")
        }
        defer { secp256k1_context_destroy(context) }
        var signature = secp256k1_ecdsa_recoverable_signature()
        guard secp256k1_ecdsa_recoverable_signature_parse_compact(
            context, &signature, &compact, recovery == 0 ? 0 : 1
        ) == 1 else {
            throw EthereumTransferProbeError.rpc("Invalid recoverable signature")
        }
        // Independent recovery: pinned Web3's message initializer hashes the signature,
        // not the signing payload. Do not use it as the test oracle.
        var digest = SHA3(variant: .keccak256).calculate(for: message)
        var publicKey = secp256k1_pubkey()
        guard secp256k1_ecdsa_recover(context, &publicKey, &signature, &digest) == 1 else {
            throw EthereumTransferProbeError.rpc("Cannot recover transaction signer")
        }
        var serialized = Array(repeating: UInt8(0), count: 65)
        var length = serialized.count
        guard secp256k1_ec_pubkey_serialize(
            context, &serialized, &length, &publicKey, UInt32(SECP256K1_EC_UNCOMPRESSED)
        ) == 1, length == 65 else {
            throw EthereumTransferProbeError.rpc("Cannot serialize recovered signer")
        }
        let addressHash = SHA3(variant: .keccak256).calculate(for: Array(serialized.dropFirst()))
        return try EthereumAddress(rawAddress: Array(addressHash.suffix(20))).hex(eip55: false)
    }

    private struct SigningPayload {
        let message: [UInt8]
        let recovery: BigUInt
        let signatureOffset: Int
    }

    private func signingPayload() throws -> SigningPayload {
        if typed {
            let message = try [2] + RLPEncoder().encode(.array(Array(fields.prefix(9))))
            let recovery = try number(9)
            return SigningPayload(message: message, recovery: recovery, signatureOffset: 10)
        } else {
            let chain = try chainId()
            let message = try RLPEncoder().encode(.array(Array(fields.prefix(6)) + [
                .bigUInt(chain),
                .bigUInt(0),
                .bigUInt(0)
            ]))
            let recovery = try number(6) - 35 - chain * 2
            return SigningPayload(message: message, recovery: recovery, signatureOffset: 7)
        }
    }
}
