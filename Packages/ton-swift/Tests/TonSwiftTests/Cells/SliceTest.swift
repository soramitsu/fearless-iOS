import XCTest
@testable import TonSwift

final class SliceTest: XCTestCase {

    func testKnownPrimitiveWireValuesAndTruncation() throws {
        XCTAssertEqual(try Slice(data: Data([0x80])).loadInt(bits: 8), -128)
        XCTAssertEqual(try Slice(data: Data([0x7f])).loadInt(bits: 8), 127)
        // VarUInteger 16: four length bits, followed by that many bytes.
        let variable = Slice(bits: try Bitstring(binaryString: "00100000000100000000"))
        XCTAssertEqual(try variable.loadVarUintBig(limit: 16), 256)
        let coins = Slice(bits: try Bitstring(binaryString: "000111111111"))
        XCTAssertEqual(try coins.loadCoins().amount, 255)
        XCTAssertThrowsError(try Slice(data: Data([0x20])).loadVarUintBig(limit: 16))
        XCTAssertThrowsError(try Slice(data: Data()).loadInt(bits: 8))
    }
    
    func testSlice() throws {
        // should read uints from slice
        for _ in 0..<1000 {
            let a = UInt64.random(in: 0..<10000000)
            let b = UInt64.random(in: 0..<10000000)
            let builder = Builder()
            try builder.store(uint: a, bits: 48)
            try builder.store(uint: b, bits: 48)
            
            let bits = builder.bitstring()
            let slice = try Cell(bits: bits).beginParse()
            XCTAssertEqual(try slice.preloadUint(bits: 48), a)
            XCTAssertEqual(try slice.loadUint(bits: 48), a)
            XCTAssertEqual(try slice.preloadUint(bits: 48), b)
            XCTAssertEqual(try slice.loadUint(bits: 48), b)

            let bits2 = builder.bitstring()
            let slice2 = Slice(bits: bits2)
            XCTAssertEqual(try slice2.preloadUint(bits: 48), a)
            XCTAssertEqual(try slice2.loadUint(bits: 48), a)
            XCTAssertEqual(try slice2.preloadUint(bits: 48), b)
            XCTAssertEqual(try slice2.loadUint(bits: 48), b)

        }
    }

}
