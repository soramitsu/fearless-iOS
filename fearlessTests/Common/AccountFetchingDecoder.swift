@testable import fearless
import Foundation
import SSFUtils

// The fixture injects decoded runtime JSON at the SCALE boundary. The service's
// real operation graph, storage-path selection and account model mapping still run.
final class AccountFetchingDecoder: DynamicScaleDecoding {
    let data: Data
    var remained: Int { data.count }
    init(data: Data) { self.data = data }
    func read(type _: String) throws -> JSON { try JSONDecoder().decode(JSON.self, from: data) }
    private func unsupported() -> NSError { NSError(domain: "unexpected decoder operation", code: 1) }
    func readOption(type _: String) throws -> JSON { throw unsupported() }
    func readVector(type _: String) throws -> JSON { throw unsupported() }
    func readCompact(type _: String) throws -> JSON { throw unsupported() }
    func readFixedArray(type _: String, length _: UInt64) throws -> JSON { throw unsupported() }
    func readBytes(length _: Int) throws -> JSON { throw unsupported() }
    func readString() throws -> JSON { throw unsupported() }
    func readU8() throws -> JSON { throw unsupported() }
    func readU16() throws -> JSON { throw unsupported() }
    func readU32() throws -> JSON { throw unsupported() }
    func readU64() throws -> JSON { throw unsupported() }
    func readU128() throws -> JSON { throw unsupported() }
    func readU256() throws -> JSON { throw unsupported() }
    func readI8() throws -> JSON { throw unsupported() }
    func readI16() throws -> JSON { throw unsupported() }
    func readI32() throws -> JSON { throw unsupported() }
    func readI64() throws -> JSON { throw unsupported() }
    func readI128() throws -> JSON { throw unsupported() }
    func readI256() throws -> JSON { throw unsupported() }
    func readBool() throws -> JSON { throw unsupported() }
    func read<T: ScaleCodable>() throws -> T { throw unsupported() }
}
