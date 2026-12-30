import BigInt
import FearlessWalletConnect
import Foundation
import WalletCore

enum EthereumWebsiteParameters {
    private static let quantityFields: Set<String> = [
        "chainId", "type", "nonce", "value", "gas", "gasLimit", "gasPrice", "maxPriorityFeePerGas", "maxFeePerGas"
    ]

    static func transaction(_ params: JSONValue, address: String) throws -> [String: String] {
        guard let args = params.arrayValue, args.count == 1, let object = args[0].objectValue,
              object["from"]?.stringValue?.lowercased() == address.lowercased() else { throw JSONRPCError.invalidParams }
        var fields = [String: String]()
        for (key, value) in object {
            if key == "accessList", value == .array([]) { continue }
            if (key == "chainId" || key == "type"), let number = value.numberValue {
                // Dapps may leave these identifiers as JavaScript numbers. Require an exact safe integer.
                guard let id = number.uint64Value, id <= 9_007_199_254_740_991, String(id) == number.text else {
                    throw JSONRPCError.invalidParams
                }
                fields[key] = "0x" + String(id, radix: 16)
            } else {
                guard let text = value.stringValue else { throw JSONRPCError.invalidParams }
                fields[key] = Self.quantityFields.contains(key) ? try transactionQuantity(text) : text
            }
        }
        return fields
    }

    /// ethers BigNumber.toHexString() pads an odd number of digits to one whole byte.
    /// Normalize this representation only on quantities; addresses and calldata retain every byte.
    private static func transactionQuantity(_ value: String) throws -> String {
        let digits = value.dropFirst(2)
        guard value.hasPrefix("0x"), (1...64).contains(digits.utf8.count), digits.utf8.allSatisfy(isHexDigit) else {
            throw JSONRPCError.invalidParams
        }
        guard digits.count > 1, digits.first == "0" else { return value }
        guard digits.count.isMultiple(of: 2), digits == "00" || digits.dropFirst().first != "0" else {
            throw JSONRPCError.invalidParams
        }
        return "0x" + digits.dropFirst()
    }

    // The signature commits to this exact EIP-712 schema, including field order and widths.
    static func permit2(_ params: JSONValue, address: String, chain: String, now: Date = Date()) throws -> EVMPermit2Allowance {
        guard let args = params.arrayValue, args.count == 2, args[0].stringValue?.lowercased() == address.lowercased(),
              let chainID = UInt64(chain) else { throw JSONRPCError.invalidParams }
        let document = try args[1].stringValue.map { try JSONParser.parse($0, maxBytes: 16_384, maxDepth: 8) } ?? args[1]
        let unsupported = JSONRPCError(code: 4200, message: "Fearless supports Permit2 single-token allowances for this signing method.")
        guard keys(document, ["types", "domain", "message", "primaryType"]), document["primaryType"] == .string("PermitSingle"),
              let types = document["types"], keys(types, ["EIP712Domain", "PermitSingle", "PermitDetails"]),
              schema(types["EIP712Domain"], ["name:string", "chainId:uint256", "verifyingContract:address"]),
              schema(types["PermitSingle"], ["details:PermitDetails", "spender:address", "sigDeadline:uint256"]),
              schema(types["PermitDetails"], ["token:address", "amount:uint160", "expiration:uint48", "nonce:uint48"])
        else { throw unsupported }
        guard let domain = document["domain"], keys(domain, ["name", "chainId", "verifyingContract"]),
              domain["name"] == .string("Permit2"), try number(domain["chainId"], bits: 64) == String(chainID),
              domain["verifyingContract"]?.stringValue?.lowercased() == EVMPermit2Allowance.verifyingContract,
              let message = document["message"], keys(message, ["details", "spender", "sigDeadline"]),
              let details = message["details"], keys(details, ["token", "amount", "expiration", "nonce"])
        else { throw JSONRPCError.invalidParams }
        let permit = try EVMPermit2Allowance(chainID: chainID, token: account(details["token"]), spender: account(message["spender"]),
                                             amount: number(details["amount"], bits: 160), expiration: number(details["expiration"], bits: 48),
                                             nonce: number(details["nonce"], bits: 48), sigDeadline: number(message["sigDeadline"], bits: 256))
        try requireCurrent(permit, now: now)
        return permit
    }

    static func requireCurrent(_ permit: EVMPermit2Allowance, now: Date = Date()) throws {
        let seconds = BigUInt(UInt64(now.timeIntervalSince1970))
        guard let deadline = BigUInt(permit.sigDeadline), deadline >= seconds,
              let end = BigUInt(permit.expiration), end == 0 || end >= seconds else {
            throw JSONRPCError(code: -32602, message: "This Permit2 allowance or signature has expired.")
        }
    }

    private static func keys(_ value: JSONValue, _ expected: Set<String>) -> Bool {
        value.objectValue.map { Set($0.keys) == expected } == true
    }

    private static func schema(_ value: JSONValue?, _ fields: [String]) -> Bool {
        guard let rows = value?.arrayValue, rows.count == fields.count else { return false }
        return zip(rows, fields).allSatisfy { row, field in
            guard keys(row, ["name", "type"]), let name = row["name"]?.stringValue, let type = row["type"]?.stringValue else { return false }
            return name + ":" + type == field
        }
    }

    private static func account(_ value: JSONValue?) throws -> String {
        guard let text = value?.stringValue, text.hasPrefix("0x"), text.utf8.count == 42,
              text.dropFirst(2).utf8.allSatisfy(isHexDigit) else { throw JSONRPCError.invalidParams }
        return text
    }

    private static func number(_ value: JSONValue?, bits: Int) throws -> String {
        guard let text = value?.stringValue ?? value?.numberValue?.text, (1...80).contains(text.utf8.count) else { throw JSONRPCError.invalidParams }
        let hex = text.hasPrefix("0x")
        let digits = hex ? text.dropFirst(2) : text[...]
        guard !digits.isEmpty, digits.utf8.allSatisfy({ hex ? isHexDigit($0) : (48...57).contains($0) }),
              let n = BigUInt(String(digits), radix: hex ? 16 : 10), n.bitWidth <= bits else { throw JSONRPCError.invalidParams }
        return String(n)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}
