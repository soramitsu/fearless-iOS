//
//  Created by Alex Vlasov on 25/10/2018.
//  Copyright © 2018 Alex Vlasov. All rights reserved.
//

import Foundation

public enum ABITypeParser {
    private enum BaseParameterType: String {
        case address
        case uint
        case int
        case bool
        case function
        case bytes
        case string
        case tuple
    }

    static func baseTypeMatch(from string: String, length: UInt64 = 0) -> ABI.Element.ParameterType? {
        switch BaseParameterType(rawValue: string) {
        case .address?:
            return .address
        case .uint?:
            return integerType(signed: false, length: length)
        case .int?:
            return integerType(signed: true, length: length)
        case .bool?:
            return .bool
        case .function?:
            return .function
        case .bytes?:
            return bytesType(length: length)
        case .string?:
            return .string
        case .tuple?:
            return .tuple(types: [ABI.Element.ParameterType]())
        default:
            return nil
        }
    }

    private static func integerType(signed: Bool, length: UInt64) -> ABI.Element.ParameterType? {
        let bits = length == 0 ? 256 : length
        guard bits <= 256, bits.isMultiple(of: 8) else { return nil }
        return signed ? .int(bits: bits) : .uint(bits: bits)
    }

    private static func bytesType(length: UInt64) -> ABI.Element.ParameterType? {
        guard length <= 32 else { return nil }
        return length == 0 ? .dynamicBytes : .bytes(length: length)
    }

    public static func parseTypeString(_ string: String) throws -> ABI.Element.ParameterType {
        let (optionalType, tail) = recursiveParseType(string)
        guard let type = optionalType, tail == nil else { throw ABI.ParsingError.elementTypeInvalid }
        return type
    }

    private static let typealiases = [
        "int": "int256",
        "uint": "uint256"
    ]

    static func recursiveParseType(_ string: String) -> (type: ABI.Element.ParameterType?, tail: String?) {
        let string = typealiases[string] ?? string
        guard let matcher = try? NSRegularExpression(
            pattern: ABI.TypeParsingExpressions.typeEatingRegex,
            options: NSRegularExpression.Options.dotMatchesLineSeparators
        ) else {
            return (nil, nil)
        }
        let match = matcher.matches(
            in: string,
            options: NSRegularExpression.MatchingOptions.anchored,
            range: string.fullNSRange
        )
        guard match.count == 1 else { return (nil, nil) }
        var tail = ""
        var type: ABI.Element.ParameterType?
        guard match[0].numberOfRanges >= 1, let baseTypeRange = Range(match[0].range(at: 1), in: string) else { return (
            nil,
            nil
        ) }
        let baseTypeString = String(string[baseTypeRange])
        if match[0].numberOfRanges >= 2, let exactTypeRange = Range(match[0].range(at: 2), in: string) {
            let typeString = String(string[exactTypeRange])
            if match[0].numberOfRanges >= 3, let lengthRange = Range(match[0].range(at: 3), in: string) {
                let lengthString = String(string[lengthRange])
                guard let typeLength = UInt64(lengthString), let baseType = baseTypeMatch(
                    from: typeString,
                    length: typeLength
                ) else { return (nil, nil) }
                type = baseType
            } else {
                guard let baseType = baseTypeMatch(from: typeString, length: 0) else { return (nil, nil) }
                type = baseType
            }
        } else {
            guard let baseType = baseTypeMatch(from: baseTypeString, length: 0) else { return (nil, nil) }
            type = baseType
        }
        tail = string.replacingCharacters(in: string.range(of: baseTypeString)!, with: "")
        if tail == "" {
            return (type, nil)
        }
        return recursiveParseArray(baseType: type!, string: tail)
    }

    static func recursiveParseArray(
        baseType: ABI.Element.ParameterType,
        string: String
    ) -> (type: ABI.Element.ParameterType?, tail: String?) {
        guard let matcher = try? NSRegularExpression(
            pattern: ABI.TypeParsingExpressions.arrayEatingRegex,
            options: NSRegularExpression.Options.dotMatchesLineSeparators
        ) else {
            return (nil, nil)
        }
        let match = matcher.matches(
            in: string,
            options: NSRegularExpression.MatchingOptions.anchored,
            range: string.fullNSRange
        )
        guard match.count == 1 else { return (nil, nil) }
        var tail = ""
        var type: ABI.Element.ParameterType?
        guard match[0].numberOfRanges >= 1,
              let baseArrayRange = Range(match[0].range(at: 1), in: string) else { return (
            nil,
            nil
        ) }
        let baseArrayString = String(string[baseArrayRange])
        if match[0].numberOfRanges >= 2, let exactArrayRange = Range(match[0].range(at: 2), in: string) {
            let lengthString = String(string[exactArrayRange])
            guard let arrayLength = UInt64(lengthString) else { return (nil, nil) }
            let baseType = ABI.Element.ParameterType.array(type: baseType, length: arrayLength)
            type = baseType
        } else {
            let baseType = ABI.Element.ParameterType.array(type: baseType, length: 0)
            type = baseType
        }
        tail = string.replacingCharacters(in: string.range(of: baseArrayString)!, with: "")
        if tail == "" {
            return (type, nil)
        }
        return recursiveParseArray(baseType: type!, string: tail)
    }
}
