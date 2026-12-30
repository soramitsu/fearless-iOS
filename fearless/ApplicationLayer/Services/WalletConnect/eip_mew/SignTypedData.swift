//
//  SignTypedData.swift
//  MEWwalletKit
//
//  Created by Nail Galiaskarov on 3/16/21.
//  Copyright © 2021 MyEtherWallet Inc. All rights reserved.
//

import Foundation
import CryptoSwift
import SSFModels

public enum TypedMessageSignError: Error {
    case invalidVersion
    case invalidData
    case unknown(String)

    func messageError() -> String {
        switch self {
        case let .unknown(string):
            return string
        case .invalidVersion:
            return "Invalid version"
        case .invalidData:
            return "Invalid data"
        }
    }
}

public enum SignTypedDataVersion {
    // swiftlint:disable:next identifier_name
    case v1, v3, v4
}

public struct MessageTypeProperty: Codable {
    public let name: String
    public let type: String
}

public typealias MessageTypes = [String: [MessageTypeProperty]]

public struct SignedMessagePayload {
    public let data: TypedMessage
    public let signature: String?

    public init(
        data: TypedMessage,
        signature: String?
    ) {
        self.data = data
        self.signature = signature
    }
}

public struct TypedMessage {
    public let types: MessageTypes
    public let primaryType: String
    public let domain: TypedMessageDomain
    public let message: [[String: AnyObject]]
    public let version: SignTypedDataVersion
}

public extension TypedMessage {
    private enum CodingKeys: String {
        case types
        case primaryType
        case domain
        case message
    }

    init(json: Any, version: SignTypedDataVersion) throws {
        self.version = version
        switch version {
        case .v1:
            guard let json = json as? [[String: AnyObject]] else { throw TypedMessageSignError.invalidData }
            types = [:]
            domain = .init(name: nil, version: nil, chainId: nil, verifyingContract: nil)
            primaryType = ""
            message = json

        case .v3, .v4:
            guard let json = json as? [String: Any],
                  let primaryType = json[CodingKeys.primaryType.rawValue] as? String
            else { throw TypedMessageSignError.invalidData }

            let types = (json[CodingKeys.types.rawValue] as? [String: Any]) ?? [:]
            var messageTypes = MessageTypes()
            try types.forEach {
                if let json = $0.value as? [[String: Any]] {
                    let data = try JSONSerialization.data(withJSONObject: json, options: .prettyPrinted)
                    messageTypes[$0.key] = try JSONDecoder().decode([MessageTypeProperty].self, from: data)
                }
            }
            self.types = messageTypes

            self.primaryType = primaryType

            let domain = (json[CodingKeys.domain.rawValue] as? [String: Any]) ?? [:]
            let domainData = try JSONSerialization.data(withJSONObject: domain, options: .prettyPrinted)
            self.domain = try JSONDecoder().decode(TypedMessageDomain.self, from: domainData)

            message = [(json[CodingKeys.message.rawValue] as? [String: AnyObject]) ?? [:]]
        }
    }
}

public func hash(message: TypedMessage, version: SignTypedDataVersion) throws -> Data {
    switch version {
    case .v1:
        return try hashLegacyMessage(message)

    case .v3 where message.message.count == 1, .v4 where message.message.count == 1:
        var data = try Data(hexStringSSF: "1901")

        try data.append(
            hashStruct(
                primaryType: "EIP712Domain",
                data: message.domain.encoded(),
                types: message.types,
                version: version
            )
        )

        if message.primaryType != "EIP712Domain" {
            try data.append(
                hashStruct(
                    primaryType: message.primaryType,
                    data: message.message[0],
                    types: message.types,
                    version: version
                )
            )
        }

        return data

    default:
        throw TypedMessageSignError.invalidVersion
    }
}

private func hashLegacyMessage(_ message: TypedMessage) throws -> Data {
    let data = try message.message.reduce(Data()) { partialResult, message in
        guard let type = message["type"] as? String,
              let value = message["value"] else { throw TypedMessageSignError.invalidData }
        let parsedType = try ABITypeParser.parseTypeString(type)
        guard var data = ABIEncoder.convertToData(value, type: parsedType)
        else { throw TypedMessageSignError.invalidData }
        switch parsedType {
        case let .int(bits: length), let .uint(bits: length), let .bytes(length: length):
            data.setLength(Int(clamping: length / 8))
        default:
            break
        }
        return partialResult + data
    }
    let schema = try message.message.reduce(Data()) { partialResult, message in
        guard let type = message["type"] as? String, let name = message["name"] as? String,
              let data = ABIEncoder.convertToData(
                  "\(type) \(name)" as AnyObject,
                  type: .string
              ) else { throw TypedMessageSignError.invalidData }
        return partialResult + data
    }

    let sha3schema = schema.sha3(.keccak256) as AnyObject
    let sha3message = data.sha3(.keccak256) as AnyObject

    guard let hash = ABIEncoder.encode(
        types: [.bytes(length: 32), .bytes(length: 32)],
        values: [sha3schema, sha3message]
    ) else { throw TypedMessageSignError.invalidData }
    return hash
}

public func hashStruct(
    primaryType: String,
    data: [String: AnyObject],
    types: MessageTypes,
    version: SignTypedDataVersion
) throws -> Data {
    let data = try encodeData(
        primaryType: primaryType,
        data: data,
        types: types,
        version: version
    )
    return data.sha3(.keccak256)
}

public func encodeData(
    primaryType: String,
    data: [String: AnyObject],
    types: MessageTypes,
    version: SignTypedDataVersion
) throws -> Data {
    var encodedTypes = ["bytes32"]
    var encodedValues: [AnyObject] = try [hashType(primaryType: primaryType, types: types)]

    let fieldEncoder = TypedDataFieldEncoder(types: types, version: version)

    guard let fields = types[primaryType] else { throw TypedMessageSignError.invalidData }
    for field in fields {
        // V3 skips omitted fields; V4 encodes absent structs as zero and rejects
        // absent primitive fields, matching MetaMask's EIP-712 implementation.
        if version == .v3, data[field.name] == nil {
            continue
        }
        guard let value = data[field.name] ?? (types[field.type] != nil ? NSNull() : nil) else {
            throw TypedMessageSignError.invalidData
        }
        let result = try fieldEncoder.encode(type: field.type, value: value)
        encodedTypes.append(result.type)
        encodedValues.append(result.value)
    }

    let types = try encodedTypes.map {
        try ABITypeParser.parseTypeString($0)
    }

    guard let encodedData = ABIEncoder.encode(types: types, values: encodedValues) else {
        throw TypedMessageSignError.unknown("Failed to abi encode")
    }
    return encodedData
}

public func hashType(primaryType: String, types: MessageTypes) throws -> AnyObject {
    let encoded = try encodedType(primaryType: primaryType, types: types)
    guard let data = encoded.data(using: .ascii)?.sha3(.keccak256) else {
        throw TypedMessageSignError.unknown("Invalid encoded data: \(encoded)")
    }

    return data as AnyObject
}

public func encodedType(primaryType: String, types: MessageTypes) throws -> String {
    var result = ""
    var deps = findTypeDependencies(primaryType: primaryType, types: types).filter {
        $0 != primaryType
    }

    deps = [primaryType] + deps.sorted()
    for type in deps {
        guard let children = types[type] else {
            throw TypedMessageSignError.unknown("No type definition specified: \(type)")
        }

        let joined = children
            .map { "\($0.type) \($0.name)" }
            .joined(separator: ",")

        result += "\(type)(\(joined))"
    }

    return result
}

func findTypeDependencies(primaryType: String, types: MessageTypes, results: [String] = []) -> [String] {
    let primaryType = primaryType.match(for: "^\\w*") ?? primaryType
    var results = results

    if results.contains(primaryType) {
        return results
    }

    guard let properties = types[primaryType] else {
        return results
    }

    results.append(primaryType)

    for field in properties {
        for dependency in findTypeDependencies(primaryType: field.type, types: types, results: results)
            where !results.contains(dependency) {
            results.append(dependency)
        }
    }

    return results
}
