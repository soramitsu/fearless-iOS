import Foundation

enum ABIContractVectors {
    static let transferTopic = Data([
        0xDD,
        0xF2,
        0x52,
        0xAD,
        0x1B,
        0xE2,
        0xC8,
        0x9B,
        0x69,
        0xC2,
        0xB0,
        0x68,
        0xFC,
        0x37,
        0x8D,
        0xAA,
        0x95,
        0x2B,
        0xA7,
        0xF1,
        0x63,
        0xC4,
        0xA1,
        0x16,
        0x28,
        0xF5,
        0x5A,
        0x4D,
        0xF5,
        0x23,
        0xB3,
        0xEF
    ])
    static let indexedTopic = Data([
        0x0F,
        0x3B,
        0xD0,
        0x20,
        0x9B,
        0x14,
        0x35,
        0xA9,
        0xA0,
        0x00,
        0xA9,
        0x83,
        0x27,
        0xA9,
        0x2D,
        0xA7,
        0xAB,
        0xC3,
        0x4C,
        0x69,
        0xF2,
        0x8C,
        0x00,
        0x03,
        0x08,
        0x71,
        0xBA,
        0x1A,
        0x69,
        0x15,
        0x9A,
        0x20
    ])

    static func addressWord(_ byte: UInt8) -> Data {
        Data(repeating: 0, count: 12) + Data(repeating: byte, count: 20)
    }

    // Independent ABI words; none of these fixtures uses the app's encoder.
    static func word(_ value: UInt64) -> Data {
        Data(repeating: 0, count: 24) + Data(stride(from: 56, through: 0, by: -8).map {
            UInt8(truncatingIfNeeded: value >> $0)
        })
    }

    static func body(_ bytes: Data) -> Data {
        word(UInt64(bytes.count)) + bytes + Data(repeating: 0, count: (32 - bytes.count % 32) % 32)
    }

    static func stringBody(_ text: String) -> Data { body(Data(text.utf8)) }
}
