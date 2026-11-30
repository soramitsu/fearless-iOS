import BigInt
import Foundation
import SSFModels
import WalletCore

/// Parsed EIP-1193 transaction input. Only fields that our EIP-155 / EIP-1559
/// encoder can commit to are accepted.
struct EVMWebsiteCall {
    let from, to: String
    let value: BigUInt
    let input: Data
    let nonce, gas, gasPrice, feeCap, priority, type: BigUInt?

    static func address(_ text: String) throws -> Data {
        guard text.utf8.count == 42 else { throw WalletError.invalidAddress("Expected a 20-byte Ethereum address.") }
        return try bytes(text)
    }

    static func bytes(_ text: String) throws -> Data {
        let hex = text.utf8.dropFirst(2)
        guard text.hasPrefix("0x"), hex.count.isMultiple(of: 2), hex.count <= 256 * 1024,
              hex.allSatisfy(isHex) else { throw WalletError.transferRejected("Invalid Ethereum transaction data.") }
        return hex.isEmpty ? Data() : try Data(hexStringSSF: text)
    }

    private static func isHex(_ c: UInt8) -> Bool {
        (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c)
    }

    static func quantity(_ text: String) throws -> BigUInt {
        let hex = text.utf8.dropFirst(2)
        guard text.hasPrefix("0x"), (1...64).contains(hex.count), hex.allSatisfy(isHex),
              hex.count == 1 || hex.first != 48,
              let n = BigUInt(text.dropFirst(2), radix: 16) else {
            throw WalletError.transferRejected("Expected an Ethereum hex quantity.")
        }
        return n
    }

    init(fields: [String: String], address: String, chain: UInt64) throws {
        let supported = ["from", "to", "data", "input", "value", "nonce", "gas", "gasLimit",
                         "gasPrice", "maxFeePerGas", "maxPriorityFeePerGas", "chainId", "type"]
        guard Set(fields.keys).isSubset(of: supported) else {
            throw WalletError.transferRejected("The website requested an unsupported Ethereum transaction field.")
        }
        guard let sender = fields["from"], try Self.address(sender) == Self.address(address) else {
            throw WalletError.transferRejected("The transaction sender differs from the connected account.")
        }
        guard let recipient = fields["to"] else { throw WalletError.transferRejected("Contract deployment is unsupported.") }
        _ = try Self.address(recipient)
        if let id = fields["chainId"], try Self.quantity(id) != BigUInt(chain) {
            throw WalletError.transferRejected("The transaction belongs to a different network.")
        }
        let data = try fields["data"].map(Self.bytes)
        let otherData = try fields["input"].map(Self.bytes)
        let gasLimit = try fields["gasLimit"].map(Self.quantity)
        let gasField = try fields["gas"].map(Self.quantity)
        guard data == nil || otherData == nil || data == otherData,
              gasLimit == nil || gasField == nil || gasLimit == gasField else {
            throw WalletError.transferRejected("The transaction contains conflicting fields.")
        }
        from = address
        to = recipient
        input = data ?? otherData ?? Data()
        gas = gasLimit ?? gasField
        value = try fields["value"].map(Self.quantity) ?? 0
        nonce = try fields["nonce"].map(Self.quantity)
        type = try fields["type"].map(Self.quantity)
        gasPrice = try fields["gasPrice"].map(Self.quantity)
        feeCap = try fields["maxFeePerGas"].map(Self.quantity)
        priority = try fields["maxPriorityFeePerGas"].map(Self.quantity)
        let hasModernFees = feeCap != nil || priority != nil
        guard type == nil || type == 0 || type == 2,
              !(hasModernFees && (gasPrice != nil || type == 0)), !(gasPrice != nil && type == 2) else {
            throw WalletError.transferRejected("Unsupported or conflicting Ethereum transaction fee fields.")
        }
    }
}
