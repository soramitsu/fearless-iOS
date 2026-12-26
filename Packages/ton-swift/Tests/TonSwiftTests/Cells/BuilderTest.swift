import XCTest
@testable import TonSwift

final class BuilderTest: XCTestCase {

    func testSignedIntegersVariableUnsignedCoinsAndAddresses() throws {
        for value in [-128, -1, 0, 1, 127] {
            let builder = try Builder().store(int: value, bits: 8)
            XCTAssertEqual(builder.bitstring().bitsToPaddedBuffer(), Data([UInt8(truncatingIfNeeded: value)]))
            XCTAssertEqual(try builder.endCell().beginParse().loadInt(bits: 8), value)
        }
        for value: UInt64 in [0, 1, 255, 256, UInt64.max] {
            let cell = try Builder().store(varuint: value, limit: 16).endCell()
            XCTAssertEqual(try cell.beginParse().loadVarUintBig(limit: 16), Coins(value).amount)
            let coins = try Builder().store(coins: Coins(value)).endCell()
            XCTAssertEqual(try coins.beginParse().loadCoins().amount, Coins(value).amount)
        }
        let address = Address(workchain: -1, hash: Data(repeating: 0x42, count: 32))
        let external = ExternalAddress(value: try Bitstring(binaryString: "101011"))
        let slice = try Builder().store(address).store(external).endCell().beginParse()
        XCTAssertEqual(try Address.loadFrom(slice: slice), address)
        XCTAssertEqual(try ExternalAddress.loadFrom(slice: slice).value, external.value)
        // Signed variable integers are not an API provided by this package.
    }

    func testBuilder() throws {
        // should read uints from builder
        for _ in 0..<1000 {
            let a = UInt64.random(in: 0..<10000000)
            let b = UInt64.random(in: 0..<10000000)
            let builder = Builder()
            try builder.store(uint: a, bits: 48)
            try builder.store(uint: b, bits: 48)
            
            let bits = builder.bitstring()
            let reader = Slice(bits: bits)
            XCTAssertEqual(try reader.preloadUint(bits: 48), a)
            XCTAssertEqual(try reader.loadUint(bits: 48), a)
            XCTAssertEqual(try reader.preloadUint(bits: 48), b)
            XCTAssertEqual(try reader.loadUint(bits: 48), b)
        }
        
    }
}
