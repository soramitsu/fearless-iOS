//
//  Created by Alex Vlasov on 25/10/2018.
//  Copyright © 2018 Alex Vlasov. All rights reserved.
//

import Foundation
import BigInt
import CryptoSwift
import SSFModels

public struct ABIEncoder {}

public extension ABIEncoder {
    static func convertToBigUInt(_ value: AnyObject) -> BigUInt? {
        if let number = value as? BigUInt {
            return number
        }
        if let number = value as? BigInt {
            return number.sign == .plus ? number.magnitude : nil
        }
        if let text = value as? String {
            return text.hasHexPrefix() ? BigUInt(text.stringRemoveHexPrefix(), radix: 16) : BigUInt(text, radix: 10)
        }
        if let number = value as? UInt64 {
            return BigUInt(number)
        }
        guard let number = value as? Int64, number >= 0 else { return nil }
        return BigUInt(number)
    }

    static func convertToBigInt(_ value: AnyObject) -> BigInt? {
        if let number = value as? BigUInt {
            return BigInt(number)
        }
        if let number = value as? BigInt {
            return number
        }
        if let text = value as? String {
            return text.hasHexPrefix() ? BigInt(text.stringRemoveHexPrefix(), radix: 16) : BigInt(text, radix: 10)
        }
        if let number = value as? Int64 {
            return BigInt(number)
        }
        if let number = value as? UInt64 {
            return BigInt(number)
        }
        return nil
    }

    static func convertToData(_ value: AnyObject, type: ABI.Element.ParameterType) -> Data? {
        switch value {
        case let input as Data:
            return input
        case let input as String:
            if type.isNumber {
                guard let value = IntegerLiteralType(input) else { return nil }
                return convertToData(value as AnyObject, type: type)
            }
            if input.hasHexPrefix() {
                return try? Data(hexStringSSF: input)
            }
            return input.data(using: .utf8)
        case let input as [UInt8]:
            return Data(input)
        case let input as Address:
            return input.data
        case let input as [IntegerLiteralType]:
            return dataFromIntegerBytes(input)
        case is IntegerLiteralType:
            return convertToBigInt(value)?.toTwosComplement()
        default:
            return nil
        }
        return nil
    }

    private static func dataFromIntegerBytes(_ values: [IntegerLiteralType]) -> Data? {
        let bytes = values.compactMap(UInt8.init(exactly:))
        guard bytes.count == values.count else { return nil }
        return Data(bytes)
    }

    static func encode(types: [ABI.Element.InOut], values: [AnyObject]) -> Data? {
        guard types.count == values.count else { return nil }
        let params = types.compactMap { element -> ABI.Element.ParameterType in
            element.type
        }
        return encode(types: params, values: values)
    }

    static func encode(types: [ABI.Element.ParameterType], values: [AnyObject]) -> Data? {
        guard types.count == values.count else { return nil }
        var tails = [Data]()
        var heads = [Data]()
        for index in 0 ..< types.count {
            let encoded = encodeSingleType(type: types[index], value: values[index])
            guard let encoding = encoded else { return nil }
            if types[index].isStatic {
                heads.append(encoding)
                tails.append(Data())
            } else {
                heads.append(Data(repeating: 0x0, count: 32))
                tails.append(encoding)
            }
        }
        var headsConcatenated = Data()
        for head in heads {
            headsConcatenated.append(head)
        }
        var tailsPointer = BigUInt(headsConcatenated.count)
        headsConcatenated = Data()
        var tailsConcatenated = Data()
        for index in 0 ..< types.count {
            let head = heads[index]
            let tail = tails[index]
            if !types[index].isStatic {
                guard let newHead = tailsPointer.abiEncode(bits: 256) else { return nil }
                headsConcatenated.append(newHead)
                tailsConcatenated.append(tail)
                tailsPointer += BigUInt(tail.count)
            } else {
                headsConcatenated.append(head)
                tailsConcatenated.append(tail)
            }
        }
        return headsConcatenated + tailsConcatenated
    }

    private static func encodeAddress(_ value: AnyObject) -> Data? {
        let data: Data?
        switch value {
        case let string as String: data = Address(address: string)?.data
        case let address as Address: data = address.data
        case let bytes as Data: data = bytes
        default: data = nil
        }
        guard let data, data.count == 20 else { return nil }
        return data.setLengthLeft(32)
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func encodeSingleType(type: ABI.Element.ParameterType, value: AnyObject) -> Data? {
        switch type {
        case let .uint(bits):
            guard bits > 0, bits <= 256, bits.isMultiple(of: 8),
                  let number = convertToBigUInt(value), number.bitWidth <= Int(bits) else { return nil }
            return number.abiEncode(bits: 256)
        case let .int(bits):
            guard bits > 0, bits <= 256, bits.isMultiple(of: 8),
                  let number = convertToBigInt(value) else { return nil }
            let bound = BigInt(1) << Int(bits - 1)
            guard number >= -bound, number < bound else { return nil }
            return number.abiEncode(bits: 256)
        case .address:
            return encodeAddress(value)
        case .bool:
            if let bool = value as? Bool {
                if bool {
                    return BigUInt(1).abiEncode(bits: 256)
                } else {
                    return BigUInt(0).abiEncode(bits: 256)
                }
            }
        case let .bytes(length):
            guard let data = convertToData(value, type: type) else { break }
            guard length > 0, length <= 32, data.count == length else { return nil }
            return data.setLengthRight(32)
        case .string:
            if let string = value as? String {
                var dataGuess: Data?
                if string.hasHexPrefix() {
                    dataGuess = try? Data(hexStringSSF: string.lowercased())
                } else {
                    dataGuess = string.data(using: .utf8)
                }
                guard let data = dataGuess else { break }
                let minLength = ((data.count + 31) / 32) * 32
                let paddedData = data.setLengthRight(minLength)
                let length = BigUInt(data.count)
                guard let head = length.abiEncode(bits: 256) else { break }
                return head + paddedData
            }
        case .dynamicBytes:
            guard let data = convertToData(value, type: type) else { break }
            let minLength = ((data.count + 31) / 32) * 32
            let paddedData = data.setLengthRight(minLength)
            let length = BigUInt(data.count)
            guard let head = length.abiEncode(bits: 256) else { break }
            return head + paddedData
        case let .array(type: subType, length: length):
            switch type.arraySize {
            case .dynamicSize:
                guard length == 0, let val = value as? [AnyObject],
                      let lengthEncoding = BigUInt(val.count).abiEncode(bits: 256) else { break }
                if subType.isStatic {
                    // work in a previous context
                    var toReturn = Data()
                    for index in 0 ..< val.count {
                        let encoded = encodeSingleType(type: subType, value: val[index])
                        guard let encoding = encoded else { return nil }
                        toReturn.append(encoding)
                    }
                    return lengthEncoding + toReturn
                    //                    print("Dynamic array of static types encoding :\n" +
                    //                    String(total.toHexString()))
                } else {
                    // create new context
                    var tails = [Data]()
                    var heads = [Data]()
                    for index in 0 ..< val.count {
                        let encoded = encodeSingleType(type: subType, value: val[index])
                        guard let encoding = encoded else { return nil }
                        heads.append(Data(repeating: 0x0, count: 32))
                        tails.append(encoding)
                    }
                    var headsConcatenated = Data()
                    for headData in heads {
                        headsConcatenated.append(headData)
                    }
                    var tailsPointer = BigUInt(headsConcatenated.count)
                    headsConcatenated = Data()
                    var tailsConcatenated = Data()
                    for index in 0 ..< val.count {
                        let head = heads[index]
                        let tail = tails[index]
                        if tail != Data() {
                            guard let newHead = tailsPointer.abiEncode(bits: 256) else { return nil }
                            headsConcatenated.append(newHead)
                            tailsConcatenated.append(tail)
                            tailsPointer += BigUInt(tail.count)
                        } else {
                            headsConcatenated.append(head)
                            tailsConcatenated.append(tail)
                        }
                    }
                    return lengthEncoding + headsConcatenated + tailsConcatenated
                    //                    print("Dynamic array of dynamic types encoding :\n" +
                    //                    String(total.toHexString()))
                }
            case let .staticSize(staticLength):
                guard staticLength != 0, let val = value as? [AnyObject], staticLength == val.count else { break }
                if subType.isStatic {
                    // work in a previous context
                    var toReturn = Data()
                    for index in 0 ..< val.count {
                        let encoded = encodeSingleType(type: subType, value: val[index])
                        guard let encoding = encoded else { return nil }
                        toReturn.append(encoding)
                    }
                    //                    print("Static array of static types encoding :\n" +
                    //                    String(toReturn.toHexString()))
                    return toReturn
                } else {
                    // create new context
                    var tails = [Data]()
                    var heads = [Data]()
                    for index in 0 ..< val.count {
                        let encoded = encodeSingleType(type: subType, value: val[index])
                        guard let encoding = encoded else { return nil }
                        heads.append(Data(repeating: 0x0, count: 32))
                        tails.append(encoding)
                    }
                    var headsConcatenated = Data()
                    for headData in heads {
                        headsConcatenated.append(headData)
                    }
                    var tailsPointer = BigUInt(headsConcatenated.count)
                    headsConcatenated = Data()
                    var tailsConcatenated = Data()
                    for index in 0 ..< val.count {
                        let tail = tails[index]
                        guard let newHead = tailsPointer.abiEncode(bits: 256) else { return nil }
                        headsConcatenated.append(newHead)
                        tailsConcatenated.append(tail)
                        tailsPointer += BigUInt(tail.count)
                    }
                    return headsConcatenated + tailsConcatenated
                    //                    print("Static array of dynamic types encoding :\n" +
                    //                    String(total.toHexString()))
                }
            case .notArray:
                break
            }
        case let .tuple(types: subTypes):
            var tails = [Data]()
            var heads = [Data]()
            guard let val = value as? [AnyObject], val.count == subTypes.count else { return nil }
            for index in 0 ..< subTypes.count {
                let encoded = encodeSingleType(type: subTypes[index], value: val[index])
                guard let encoding = encoded else { return nil }
                if subTypes[index].isStatic {
                    heads.append(encoding)
                    tails.append(Data())
                } else {
                    heads.append(Data(repeating: 0x0, count: 32))
                    tails.append(encoding)
                }
            }
            var headsConcatenated = Data()
            for headData in heads {
                headsConcatenated.append(headData)
            }
            var tailsPointer = BigUInt(headsConcatenated.count)
            headsConcatenated = Data()
            var tailsConcatenated = Data()
            for index in 0 ..< subTypes.count {
                let head = heads[index]
                let tail = tails[index]
                if !subTypes[index].isStatic {
                    guard let newHead = tailsPointer.abiEncode(bits: 256) else { return nil }
                    headsConcatenated.append(newHead)
                    tailsConcatenated.append(tail)
                    tailsPointer += BigUInt(tail.count)
                } else {
                    headsConcatenated.append(head)
                    tailsConcatenated.append(tail)
                }
            }
            return headsConcatenated + tailsConcatenated
        case .function:
            guard let data = value as? Data, data.count == 24 else { return nil }
            return data.setLengthRight(32)
        }
        return nil
    }
}
