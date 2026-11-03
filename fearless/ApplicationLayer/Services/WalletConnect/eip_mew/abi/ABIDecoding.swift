//
//  Created by Alex Vlasov on 25/10/2018.
//  Copyright © 2018 Alex Vlasov. All rights reserved.
//

import Foundation
import BigInt
import CryptoSwift

// swiftlint:disable identifier_name

public struct ABIDecoder {
    /// Bounds zero-byte output expansion in one public decode operation.
    /// Each zero-width array entry, tuple member, and top-level field consumes one unit.
    /// Ordinary byte-backed values remain bounded by input size. Exceeding this limit
    /// rejects the entire decode without truncating values or affecting later calls.
    public static let maximumZeroWidthElements: UInt64 = 4096
}

public extension ABIDecoder {
    static func decode(types: [ABI.Element.InOut], data: Data) -> [AnyObject]? {
        let params = types.compactMap { (el) -> ABI.Element.ParameterType in
            el.type
        }
        return decode(types: params, data: data)
    }

    static func decode(types: [ABI.Element.ParameterType], data: Data) -> [AnyObject]? {
        //        print("Full data: \n" + data.toHexString())
        var toReturn = [AnyObject]()
        var consumed: UInt64 = 0
        var remainingZeroWidthElements = maximumZeroWidthElements
        for i in 0 ..< types.count {
            if types[i].isStatic, types[i].memoryUsage == 0 {
                guard consumeZeroWidthElements(1, remaining: &remainingZeroWidthElements) else { return nil }
            }
            let (v, c) = decodeSignleType(
                type: types[i], data: data, pointer: consumed,
                remainingZeroWidthElements: &remainingZeroWidthElements
            )
            guard let valueUnwrapped = v, let consumedUnwrapped = c else { return nil }
            toReturn.append(valueUnwrapped)
            guard consumedUnwrapped <= UInt64(data.count) - consumed else { return nil }
            consumed += consumedUnwrapped
        }
        guard toReturn.count == types.count else { return nil }
        return toReturn
    }

    static func decodeSignleType(type: ABI.Element.ParameterType, data: Data, pointer: UInt64 = 0) -> (value: AnyObject?, bytesConsumed: UInt64?) {
        var remainingZeroWidthElements = maximumZeroWidthElements
        return decodeSignleType(
            type: type, data: data, pointer: pointer,
            remainingZeroWidthElements: &remainingZeroWidthElements
        )
    }

    private static func consumeZeroWidthElements(_ count: UInt64, remaining: inout UInt64) -> Bool {
        guard count <= remaining else { return false }
        remaining -= count
        return true
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func decodeSignleType(
        type: ABI.Element.ParameterType,
        data: Data,
        pointer: UInt64,
        remainingZeroWidthElements: inout UInt64
    ) -> (value: AnyObject?, bytesConsumed: UInt64?) {
        guard type.isValid else { return (nil, nil) }
        let (elData, nextPtr) = followTheData(type: type, data: data, pointer: pointer)
        guard let elementItself = elData, let nextElementPointer = nextPtr else {
            return (nil, nil)
        }
        switch type {
        case let .uint(bits):
            //            print("Uint256 element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let mod = BigUInt(1) << bits
            let dataSlice = elementItself[0 ..< 32]
            let v = BigUInt(dataSlice) % mod
            //            print("Uint256 element is: \n" + String(v))
            return (v as AnyObject, type.memoryUsage)
        case let .int(bits):
            //            print("Int256 element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let mod = BigInt(1) << bits
            let dataSlice = elementItself[0 ..< 32]
            let v = BigInt.fromTwosComplement(data: dataSlice) % mod
            //            print("Int256 element is: \n" + String(v))
            return (v as AnyObject, type.memoryUsage)
        case .address:
            //            print("Address element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let dataSlice = elementItself[12 ..< 32]
            let address = Address(data: dataSlice)
            // print("Address element is: \n" + String(address.address))
            return (address as AnyObject, type.memoryUsage)
        case .bool:
            //            print("Bool element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let dataSlice = elementItself[0 ..< 32]
            let v = BigUInt(dataSlice)
            //            print("Address element is: \n" + String(v))
            if v == BigUInt(1) {
                return (true as AnyObject, type.memoryUsage)
            } else if v == BigUInt(0) {
                return (false as AnyObject, type.memoryUsage)
            }
        case let .bytes(length):
            //            print("Bytes32 element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let dataSlice = elementItself[0 ..< length]
            //            print("Bytes32 element is: \n" + String(dataSlice.toHexString()))
            return (dataSlice as AnyObject, type.memoryUsage)
        case .string:
            //            print("String element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            var dataSlice = elementItself[0 ..< 32]
            guard let length = UInt64(exactly: BigUInt(dataSlice)),
                  length <= UInt64(elementItself.count - 32) else { break }
            dataSlice = elementItself[32 ..< 32 + length]
            guard let string = String(data: dataSlice, encoding: .utf8) else { break }
            //            print("String element is: \n" + String(string))
            return (string as AnyObject, type.memoryUsage)
        case .dynamicBytes:
            //            print("Bytes element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            var dataSlice = elementItself[0 ..< 32]
            guard let length = UInt64(exactly: BigUInt(dataSlice)),
                  length <= UInt64(elementItself.count - 32) else { break }
            dataSlice = elementItself[32 ..< 32 + length]
            //            print("Bytes element is: \n" + String(dataSlice.toHexString()))
            return (dataSlice as AnyObject, type.memoryUsage)
        case let .array(type: subType, length: length):
            switch type.arraySize {
            case .dynamicSize:
                //                print("Dynamic array element itself: \n" + elementItself.toHexString())
                if subType.isStatic {
                    // uint[] like, expect length and elements
                    guard elementItself.count >= 32 else { break }
                    let dataSlice = elementItself[0 ..< 32]
                    let width = subType.memoryUsage
                    guard let length = UInt64(exactly: BigUInt(dataSlice)) else { break }
                    if length == 0 { return ([AnyObject]() as AnyObject, type.memoryUsage) }
                    if width == 0 {
                        guard consumeZeroWidthElements(length, remaining: &remainingZeroWidthElements) else { break }
                    } else {
                        guard length <= UInt64(elementItself.count - 32) / width else { break }
                    }
                    var subpointer: UInt64 = 32
                    var toReturn = [AnyObject]()
                    for _ in 0 ..< length {
                        let (v, c) = decodeSignleType(
                            type: subType, data: elementItself, pointer: subpointer,
                            remainingZeroWidthElements: &remainingZeroWidthElements
                        )
                        guard let valueUnwrapped = v, let consumedUnwrapped = c else { return (nil, nil) }
                        toReturn.append(valueUnwrapped)
                        subpointer += consumedUnwrapped
                    }
                    return (toReturn as AnyObject, type.memoryUsage)
                } else {
                    // in principle is true for tuple[], so will work for string[] too
                    guard elementItself.count >= 32 else { break }
                    guard let length = UInt64(exactly: BigUInt(elementItself[0 ..< 32])),
                          length <= UInt64(elementItself.count - 32) / 32 else { break }
                    let dataSlice = Data(elementItself[32 ..< elementItself.count])
                    var subpointer: UInt64 = 0
                    var toReturn = [AnyObject]()
                    //                    print("Dynamic array sub element itself: \n" + dataSlice.toHexString())
                    for _ in 0 ..< length {
                        let (v, c) = decodeSignleType(
                            type: subType, data: dataSlice, pointer: subpointer,
                            remainingZeroWidthElements: &remainingZeroWidthElements
                        )
                        guard let valueUnwrapped = v, let consumedUnwrapped = c else { return (nil, nil) }
                        toReturn.append(valueUnwrapped)
                        subpointer += consumedUnwrapped
                    }
                    return (toReturn as AnyObject, nextElementPointer - pointer)
                }
            case let .staticSize(staticLength):
                //                print("Static array element itself: \n" + elementItself.toHexString())
                guard length == staticLength else { break }
                let width = subType.memoryUsage
                if width == 0 {
                    guard consumeZeroWidthElements(length, remaining: &remainingZeroWidthElements) else { break }
                } else {
                    guard length <= UInt64(elementItself.count) / width else { break }
                }
                var toReturn = [AnyObject]()
                var consumed: UInt64 = 0
                for _ in 0 ..< length {
                    let (v, c) = decodeSignleType(
                        type: subType, data: elementItself, pointer: consumed,
                        remainingZeroWidthElements: &remainingZeroWidthElements
                    )
                    guard let valueUnwrapped = v, let consumedUnwrapped = c else { return (nil, nil) }
                    toReturn.append(valueUnwrapped)
                    consumed += consumedUnwrapped
                }
                if subType.isStatic {
                    return (toReturn as AnyObject, consumed)
                } else {
                    return (toReturn as AnyObject, nextElementPointer - pointer)
                }
            case .notArray:
                break
            }
        case let .tuple(types: subTypes):
            let zeroWidthMembers = UInt64(subTypes.lazy.filter { $0.isStatic && $0.memoryUsage == 0 }.count)
            guard consumeZeroWidthElements(zeroWidthMembers, remaining: &remainingZeroWidthElements) else { break }
            //            print("Tuple element itself: \n" + elementItself.toHexString())
            var toReturn = [AnyObject]()
            var consumed: UInt64 = 0
            for i in 0 ..< subTypes.count {
                let (v, c) = decodeSignleType(
                    type: subTypes[i], data: elementItself, pointer: consumed,
                    remainingZeroWidthElements: &remainingZeroWidthElements
                )
                guard let valueUnwrapped = v, let consumedUnwrapped = c else { return (nil, nil) }
                toReturn.append(valueUnwrapped)
                consumed += consumedUnwrapped
            }
            //            print("Tuple element is: \n" + String(describing: toReturn))
            if type.isStatic {
                return (toReturn as AnyObject, consumed)
            } else {
                return (toReturn as AnyObject, nextElementPointer - pointer)
            }
        case .function:
            //            print("Function element itself: \n" + elementItself.toHexString())
            guard elementItself.count >= 32 else { break }
            let dataSlice = elementItself[0 ..< 24]
            //            print("Function element is: \n" + String(dataSlice.toHexString()))
            return (dataSlice as AnyObject, type.memoryUsage)
        }
        return (nil, nil)
    }

    fileprivate static func followTheData(type: ABI.Element.ParameterType, data: Data, pointer: UInt64 = 0) -> (elementEncoding: Data?, nextElementPointer: UInt64?) {
        //        print("Follow the data: \n" + data.toHexString())
        //        print("At pointer: \n" + String(pointer))
        let available = UInt64(data.count)
        guard pointer <= available, type.memoryUsage <= available - pointer else { return (nil, nil) }
        if type.isStatic {
            let elementItself = data[pointer ..< pointer + type.memoryUsage]
            let nextElement = pointer + type.memoryUsage
            //            print("Got element itself: \n" + elementItself.toHexString())
            //            print("Next element pointer: \n" + String(nextElement))
            return (Data(elementItself), nextElement)
        } else {
            let dataSlice = data[pointer ..< pointer + type.memoryUsage]
            let bn = BigUInt(dataSlice)
            if bn > UINT64_MAX || bn >= data.count {
                // there are ERC20 contracts that use bytes32 intead of string. Let's be optimistic and return some data
                if case .string = type {
                    let nextElement = pointer + type.memoryUsage
                    let preambula = BigUInt(32).abiEncode(bits: 256)!
                    return (preambula + Data(dataSlice), nextElement)
                } else if case .dynamicBytes = type {
                    let nextElement = pointer + type.memoryUsage
                    let preambula = BigUInt(32).abiEncode(bits: 256)!
                    return (preambula + Data(dataSlice), nextElement)
                }
                return (nil, nil)
            }
            let elementPointer = UInt64(bn)
            let elementItself = data[elementPointer ..< UInt64(data.count)]
            let nextElement = pointer + type.memoryUsage
            //            print("Got element itself: \n" + elementItself.toHexString())
            //            print("Next element pointer: \n" + String(nextElement))
            return (Data(elementItself), nextElement)
        }
    }

    static func decodeLog(event: ABI.Element.Event, eventLogTopics: [Data], eventLogData: Data) -> [String: Any]? {
        let topicOffset = event.anonymous ? 0 : 1
        if !event.anonymous, eventLogTopics.first != event.topic { return nil }
        guard eventLogTopics.allSatisfy({ $0.count == 32 }) else { return nil }
        var eventContent = [String: Any]()
        eventContent["name"] = event.name
        let logs = eventLogTopics
        let dataForProcessing = eventLogData
        let indexedInputs = event.inputs.filter { (inp) -> Bool in
            inp.indexed
        }
        let nonIndexedInputs = event.inputs.filter { (inp) -> Bool in
            !inp.indexed
        }
        let nonIndexedTypes = nonIndexedInputs.compactMap { (inp) -> ABI.Element.ParameterType in
            inp.type
        }
        guard logs.count == indexedInputs.count + topicOffset else { return nil }
        var indexedValues = [AnyObject]()
        for i in 0 ..< indexedInputs.count {
            let data = logs[i + topicOffset]
            let input = indexedInputs[i]
            if !input.type.isStatic || input.type.isArray || input.type.isTuple || input.type.memoryUsage != 32 {
                let (v, _) = ABIDecoder.decodeSignleType(type: .bytes(length: 32), data: data)
                guard let valueUnwrapped = v else { return nil }
                indexedValues.append(valueUnwrapped)
            } else {
                let (v, _) = ABIDecoder.decodeSignleType(type: input.type, data: data)
                guard let valueUnwrapped = v else { return nil }
                indexedValues.append(valueUnwrapped)
            }
        }
        let v = ABIDecoder.decode(types: nonIndexedTypes, data: dataForProcessing)
        guard let nonIndexedValues = v else { return nil }
        var indexedInputCounter = 0
        var nonIndexedInputCounter = 0
        for i in 0 ..< event.inputs.count {
            let el = event.inputs[i]
            if el.indexed {
                let name = "\(i)"
                let value = indexedValues[indexedInputCounter]
                eventContent[name] = value
                if el.name != "" {
                    eventContent[el.name] = value
                }
                indexedInputCounter += 1
            } else {
                let name = "\(i)"
                let value = nonIndexedValues[nonIndexedInputCounter]
                eventContent[name] = value
                if el.name != "" {
                    eventContent[el.name] = value
                }
                nonIndexedInputCounter += 1
            }
        }
        return eventContent
    }
}
