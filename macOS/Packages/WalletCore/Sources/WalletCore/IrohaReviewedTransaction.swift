import Foundation

public enum IrohaTransactionReviewError: LocalizedError {
    case unsupported, invalid, accountMismatch, expired

    public var errorDescription: String? {
        switch self {
        case .unsupported: "Fearless cannot review this contract, fee payer, or transaction type."
        case .invalid: "The Taira transaction contains invalid or incomplete signing data."
        case .accountMismatch: "The transaction belongs to a different network or account."
        case .expired: "The transaction has expired or its creation time is in the future."
        }
    }
}

/// An exact, signature-bound Taira DLMM call. All review fields are read from the unsigned payload.
public struct IrohaReviewedTransaction: Equatable, Sendable {
    public struct FeeLimit: Equatable, Sendable {
        public let component: String
        public let assetID: String
        public let amount: String
    }

    public let payload: Data
    public let networkID: Data
    public let publicKey: Data
    public let account: String
    public let contract: String
    public let codeHash: Data
    public let amountIn: String
    public let inputIsBase: Bool
    public let minimumOut: String
    public let feeLimits: [FeeLimit]
    public let gasLimit: UInt64
    public let creation: Date
    public let expiry: Date

    // SoraSwap DlmmRouter release manifest and its exact route_swap(quantity,int,quantity) ABI.
    static let routerCode = "c9926f6b0901cb7bdfe41321687b551d7145364862df1762da0e1a665772a7e9"
    static let routeSchema = "a8d7d21fc73e8ec96d29db911caa404fd92690d4fe24344cb16c7779b48452e7"

    public init(payload: Data, network: IrohaConnectNetwork, networkID: Data, publicKey: Data,
                account: String, now: Date = Date(), irohaHash: (Data) throws -> Data) throws {
        guard network == .taira, networkID.count == 32, publicKey.count == 32,
              !account.isEmpty, account.utf8.count <= 512 else { throw IrohaTransactionReviewError.accountMismatch }
        guard (1...65_536).contains(payload.count) else { throw IrohaTransactionReviewError.invalid }
        var tx = ReviewBytes(payload)
        guard try tx.field().variant(0).data == networkID else { throw IrohaTransactionReviewError.accountMismatch }
        var controller = try tx.field().variant(0)
        guard try controller.word(8) == 33, try controller.byteFields(33) == Data([0]) + publicKey else {
            throw IrohaTransactionReviewError.accountMismatch
        }
        try controller.finish()
        let created = try tx.field().number(8)
        var call = try tx.field().variant(1)
        contract = try call.field().string()
        guard Self.isContractAddress(contract) else { throw IrohaTransactionReviewError.invalid }
        codeHash = try call.field().data
        guard codeHash.reviewHex == Self.routerCode, try call.field().string() == "route_swap" else {
            throw IrohaTransactionReviewError.unsupported
        }
        let argumentOption = try call.field().option()
        guard var argument = argumentOption else { throw IrohaTransactionReviewError.invalid }
        let record = try argument.countedBytes()
        try call.finish()
        var fields = try record.frame(schema: "87eabd05a0dae4719e421ca815f34449", flags: 2)
        guard try fields.field().data.reviewHex == Self.routeSchema else { throw IrohaTransactionReviewError.unsupported }
        var atoms = try fields.field()
        try fields.finish()
        guard try atoms.word(8) == 3 else { throw IrohaTransactionReviewError.invalid }
        amountIn = try atoms.field().numericAtom(quantity: true, hash: irohaHash)
        let direction = try atoms.field().numericAtom(quantity: false, hash: irohaHash)
        minimumOut = try atoms.field().numericAtom(quantity: true, hash: irohaHash)
        guard amountIn != "0", minimumOut != "0", ["0", "1"].contains(direction) else {
            throw IrohaTransactionReviewError.invalid
        }
        inputIsBase = direction == "1"
        try atoms.finish()

        guard let ttl = try tx.field().option()?.number(8), (1...3_600_000).contains(ttl),
              created > 0, created <= UInt64.max - ttl else { throw IrohaTransactionReviewError.invalid }
        if let nonce = try tx.field().option() {
            guard try nonce.number(4) > 0 else { throw IrohaTransactionReviewError.invalid }
        }
        var fee = try tx.field().variant(0)
        var limits = try fee.field()
        let count = try limits.word(8)
        guard count <= 2 else { throw IrohaTransactionReviewError.unsupported }
        var decoded: [FeeLimit] = []
        var lastKind: UInt64?
        for _ in 0..<count {
            var limit = try limits.field()
            let kind = try limit.field().number(4)
            guard kind <= 1, lastKind.map({ $0 < kind }) ?? true else { throw IrohaTransactionReviewError.invalid }
            lastKind = kind
            var asset = try limit.field()
            let id = try asset.byteFields(16)
            guard id[6] >> 4 == 4, id[8] & 0xc0 == 0x80 else { throw IrohaTransactionReviewError.invalid }
            let uuid = NSUUID(uuidBytes: Array(id)).uuidString.lowercased()
            try asset.finish()
            var quantity = try limit.field()
            var mantissa = try quantity.field()
            let digits = try mantissa.mantissa()
            try mantissa.finish()
            let scale = try quantity.field().number(4)
            let amount = try ReviewBytes.decimal(digits, scale: scale)
            guard amount != "0" else { throw IrohaTransactionReviewError.invalid }
            try quantity.finish()
            try limit.finish()
            decoded.append(.init(component: kind == 0 ? "Nexus" : "Pipeline gas", assetID: uuid, amount: amount))
        }
        try limits.finish()
        feeLimits = decoded
        guard let gas = try fee.field().option()?.number(8), gas > 0 else { throw IrohaTransactionReviewError.invalid }
        gasLimit = gas
        try fee.finish()
        guard try tx.field().number(8) == 0, try tx.field().data == Data([0]) else {
            throw IrohaTransactionReviewError.unsupported
        }
        try tx.finish()
        self.payload = payload
        self.networkID = networkID
        self.publicKey = publicKey
        self.account = account
        creation = Date(timeIntervalSince1970: Double(created) / 1000)
        expiry = Date(timeIntervalSince1970: Double(created + ttl) / 1000)
        try checkTime(now)
    }

    public func checkTime(_ now: Date = Date()) throws {
        guard creation <= now.addingTimeInterval(30), now < expiry else { throw IrohaTransactionReviewError.expired }
    }

    // ContractAddressV1 is a Bech32m irohac literal for a 29-byte, version-one payload.
    private static func isContractAddress(_ value: String) -> Bool {
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)
        guard value.utf8.count == 60, value.hasPrefix("irohac1") else { return false }
        let symbols = value.utf8.dropFirst(7).compactMap { alphabet.firstIndex(of: $0) }
        guard symbols.count == 53, symbols[0] == 0, symbols[1] >> 2 == 1, symbols[46] & 7 == 0 else { return false }
        let generators: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        let hrp = Array("irohac".utf8)
        var check: UInt32 = 1
        for value in hrp.map({ Int($0 >> 5) }) + [0] + hrp.map({ Int($0 & 31) }) + symbols {
            let top = check >> 25
            check = ((check & 0x1ffffff) << 5) ^ UInt32(value)
            for index in generators.indices where (top >> index) & 1 != 0 { check ^= generators[index] }
        }
        return check == 0x2bc830a3
    }
}

private extension Data {
    var reviewHex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Compact Norito uses minimal LEB128 field lengths, little-endian u64 counts and u32 variant tags.
private struct ReviewBytes {
    let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = data }
    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, count <= data.count - offset else { throw IrohaTransactionReviewError.invalid }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }
    func finish() throws {
        guard offset == data.count else { throw IrohaTransactionReviewError.invalid }
    }
    mutating func word(_ size: Int) throws -> UInt64 {
        try bytes(size).reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
    func number(_ size: Int) throws -> UInt64 {
        var cursor = self
        let result = try cursor.word(size)
        try cursor.finish()
        return result
    }
    mutating func field() throws -> ReviewBytes {
        var length = 0
        for index in 0..<3 {
            let byte = Int(try word(1))
            length |= (byte & 127) << (7 * index)
            if byte < 128 {
                guard index == 0 || byte != 0 else { throw IrohaTransactionReviewError.invalid }
                return try ReviewBytes(bytes(length))
            }
        }
        throw IrohaTransactionReviewError.invalid
    }
    func string() throws -> String {
        var cursor = self
        let value = try cursor.field().data
        try cursor.finish()
        guard let string = String(data: value, encoding: .utf8) else { throw IrohaTransactionReviewError.invalid }
        return string
    }
    func variant(_ expected: UInt64) throws -> ReviewBytes {
        var cursor = self
        guard try cursor.word(4) == expected else { throw IrohaTransactionReviewError.unsupported }
        let item = try cursor.field()
        try cursor.finish()
        return item
    }
    func option() throws -> ReviewBytes? {
        var cursor = self
        let tag = try cursor.word(1)
        guard tag <= 1 else { throw IrohaTransactionReviewError.invalid }
        let value = tag == 1 ? try cursor.field() : nil
        try cursor.finish()
        return value
    }
    mutating func byteFields(_ count: Int) throws -> Data {
        var result = Data()
        for _ in 0..<count { result.append(UInt8(try field().number(1))) }
        return result
    }
    mutating func countedBytes() throws -> ReviewBytes {
        let size = try word(8)
        guard size <= UInt64(data.count) else { throw IrohaTransactionReviewError.invalid }
        let result = try ReviewBytes(bytes(Int(size)))
        try finish()
        return result
    }
    func frame(schema: String, flags: UInt64) throws -> ReviewBytes {
        var frame = self
        guard try frame.bytes(6) == Data([78,82,84,48,0,0]), try frame.bytes(16).reviewHex == schema,
              try frame.word(1) == 0 else { throw IrohaTransactionReviewError.invalid }
        let size = try frame.word(8)
        let checksum = try frame.word(8)
        guard size <= UInt64(data.count), try frame.word(1) == flags else { throw IrohaTransactionReviewError.invalid }
        let payload = try frame.bytes(Int(size))
        try frame.finish()
        var crc = UInt64.max
        for byte in payload {
            crc ^= UInt64(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xc96c5795d7870f42 : 0) }
        }
        guard ~crc == checksum else { throw IrohaTransactionReviewError.invalid }
        return ReviewBytes(payload)
    }
    func numericAtom(quantity: Bool, hash: (Data) throws -> Data) throws -> String {
        var vector = try variant(2)
        var pointer = try vector.countedBytes()
        guard try pointer.bytes(3) == Data([0, quantity ? 0x10 : 0x11, 1]) else { throw IrohaTransactionReviewError.invalid }
        let length = Int(try pointer.bytes(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        let frame = try pointer.bytes(length)
        guard try pointer.bytes(32) == hash(frame) else { throw IrohaTransactionReviewError.invalid }
        try pointer.finish()
        let schema = quantity ? "e4769984c81ce0e8b678f2eb06274ee3" : "07c039457363b9e1d36bbd31d93dec4a"
        var numeric = try ReviewBytes(frame).frame(schema: schema, flags: 0)
        let digits = try numeric.mantissa()
        let scale = quantity ? try numeric.word(1) : 0
        try numeric.finish()
        return try Self.decimal(digits, scale: scale)
    }
    mutating func mantissa() throws -> String {
        let count = try word(4)
        guard count <= 64 else { throw IrohaTransactionReviewError.invalid }
        let value = try bytes(Int(count))
        guard let high = value.last else { return "0" }
        guard high < 128, high != 0 || (value.count >= 2 && value[value.count - 2] >= 128) else {
            throw IrohaTransactionReviewError.invalid
        }
        var digits: [Int] = [0]
        for byte in value.reversed() {
            var carry = Int(byte)
            for i in digits.indices {
                carry += digits[i] * 256
                digits[i] = carry % 10
                carry /= 10
            }
            while carry > 0 {
                digits.append(carry % 10)
                carry /= 10
            }
        }
        return digits.reversed().map(String.init).joined()
    }
    static func decimal(_ digits: String, scale: UInt64) throws -> String {
        guard scale <= 28, scale == 0 || digits.last != "0" else { throw IrohaTransactionReviewError.invalid }
        guard scale > 0 else { return digits }
        let s = Int(scale)
        let padded = String(repeating: "0", count: max(0, s + 1 - digits.count)) + digits
        return String(padded.dropLast(s)) + "." + padded.suffix(s)
    }
}
