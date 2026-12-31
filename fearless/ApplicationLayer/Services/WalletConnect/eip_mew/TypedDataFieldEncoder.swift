import CryptoSwift
import Foundation
import SSFModels

struct TypedDataFieldEncoder {
    let types: MessageTypes
    let version: SignTypedDataVersion

    func encode(type: String, value: AnyObject) throws -> (type: String, value: AnyObject) {
        if types[type] != nil {
            return try encodeStruct(type: type, value: value)
        }
        switch type {
        case "bytes":
            guard let data = ABIEncoder.convertToData(value, type: .dynamicBytes) else {
                throw TypedMessageSignError.invalidData
            }
            return ("bytes32", data.sha3(.keccak256) as AnyObject)
        case "string":
            guard let string = value as? String, let data = string.data(using: .utf8) else {
                throw TypedMessageSignError.invalidData
            }
            return ("bytes32", data.sha3(.keccak256) as AnyObject)
        default:
            return type.last == "]" ? try encodeArray(type: type, value: value) : (type, value)
        }
    }

    private func encodeStruct(type: String, value: AnyObject) throws -> (type: String, value: AnyObject) {
        if version == .v4, value is NSNull {
            return ("bytes32", Data(repeating: 0, count: 32) as AnyObject)
        }
        guard let object = value as? [String: AnyObject] else { throw TypedMessageSignError.invalidData }
        let encoded = try encodeData(primaryType: type, data: object, types: types, version: version)
        return ("bytes32", encoded.sha3(.keccak256) as AnyObject)
    }

    private func encodeArray(type: String, value: AnyObject) throws -> (type: String, value: AnyObject) {
        guard version == .v4 else {
            throw TypedMessageSignError.unknown("Arrays are unimplemented in encoded data; use v4")
        }
        guard let array = value as? [AnyObject] else { throw TypedMessageSignError.invalidData }
        let elementType = try arrayElement(type: type, count: array.count)
        try validateElementType(elementType)
        let pairs = try array.map { item -> (ABI.Element.ParameterType, AnyObject) in
            let encoded = try encode(type: elementType, value: item)
            return try (ABITypeParser.parseTypeString(encoded.type), encoded.value)
        }
        guard let data = ABIEncoder.encode(types: pairs.map { $0.0 }, values: pairs.map { $0.1 }) else {
            throw TypedMessageSignError.invalidData
        }
        return ("bytes32", data.sha3(.keccak256) as AnyObject)
    }

    private func validateElementType(_ type: String) throws {
        let base = String(type.prefix { $0 != "[" })
        let dimensions = String(type.dropFirst(base.count))
        guard !base.isEmpty, dimensions.range(of: "^(\\[[0-9]*\\])*$", options: .regularExpression) != nil else {
            throw TypedMessageSignError.invalidData
        }
        if types[base] == nil {
            _ = try ABITypeParser.parseTypeString(base)
        }
    }

    private func arrayElement(type: String, count: Int) throws -> String {
        guard let index = type.lastIndex(of: "[") else { throw TypedMessageSignError.invalidData }
        let elementType = String(type[..<index])
        guard !elementType.isEmpty else { throw TypedMessageSignError.invalidData }
        let size = type[type.index(after: index) ..< type.index(before: type.endIndex)]
        if !size.isEmpty {
            guard size.allSatisfy({ $0 >= "0" && $0 <= "9" }), let expected = UInt64(size),
                  expected == UInt64(count) else {
                throw TypedMessageSignError.invalidData
            }
        }
        return elementType
    }
}
