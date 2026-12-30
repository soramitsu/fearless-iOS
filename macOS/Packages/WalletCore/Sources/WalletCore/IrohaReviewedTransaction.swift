import Foundation

public enum IrohaTransactionReviewError: LocalizedError, WebsiteReply {
    case unsupported, invalid, accountMismatch, expired

    public var errorDescription: String? {
        switch self {
        case .unsupported: "Fearless cannot review this contract, fee payer, or transaction type."
        case .invalid: "The Iroha transaction contains invalid or incomplete signing data."
        case .accountMismatch: "The transaction belongs to a different network or account."
        case .expired: "The transaction has expired or its creation time is in the future."
        }
    }
}

/// A single asset transfer, a transfer over Taira's bridge or a supported Taira router call. All review fields are read from the unsigned payload.
public struct IrohaReviewedTransaction: Equatable, Sendable {
    public struct FeeLimit: Equatable, Sendable {
        public let component: String
        public let assetID: String
        public let amount: String
    }

    public enum Operation: Equatable, Sendable {
        case swap(Swap)
        case transfer(Transfer)
        case bridge(Bridge)
    }

    public struct Swap: Equatable, Sendable {
        public let contract: String
        public let codeHash: Data
        public let amountIn: String
        public let inputIsBase: Bool
        public let minimumOut: String
    }

    public struct Transfer: Equatable, Sendable {
        public let recipient: String
        public let assetID: String
        public let amount: String
        public let dataspaceID: UInt64?
    }

    /// `RecordSccpMessage`: Taira locks the sender's XOR, and the bridge pays it out on the other network.
    public struct Bridge: Equatable, Sendable {
        public let destination: TonNetwork
        public let recipient: String
        public let amount: String
        /// The ledger refuses the transfer when the route has moved on to another revision.
        public let routeRevision: UInt32
    }

    public let operation: Operation
    public let network: IrohaConnectNetwork
    public let payload: Data
    public let networkID: Data
    public let publicKey: Data
    public let account: String
    public let feeLimits: [FeeLimit]
    public let gasLimit: UInt64?
    public let creation: Date
    public let expiry: Date

    // SoraSwap DlmmRouter release manifest and its exact route_swap(quantity,int,quantity) ABI.
    static let routerCode = "c9926f6b0901cb7bdfe41321687b551d7145364862df1762da0e1a665772a7e9"
    static let routeSchema = "a8d7d21fc73e8ec96d29db911caa404fd92690d4fe24344cb16c7779b48452e7"

    public init(payload: Data, network: IrohaConnectNetwork, networkID: Data, publicKey: Data,
                account: String, now: Date = Date(), irohaHash: (Data) throws -> Data) throws {
        guard networkID.count == 32, publicKey.count == 32, try network.accountAddress(publicKey: publicKey) == account else { throw IrohaTransactionReviewError.accountMismatch }
        guard (1...65_536).contains(payload.count) else { throw IrohaTransactionReviewError.invalid }
        var tx = ReviewBytes(payload)
        guard try tx.field().variant(0).data == networkID else { throw IrohaTransactionReviewError.accountMismatch }
        let signer = try network.accountID(publicKey: publicKey)
        guard try tx.field().accountID(on: network) == signer else { throw IrohaTransactionReviewError.accountMismatch }
        let created = try tx.field().number(8)
        var executable = try tx.field()
        let tag = try executable.word(4)
        let body = try executable.field()
        try executable.finish()
        switch tag {
        case 0: operation = try Self.instruction(body, network: network, sender: signer)
        case 1 where network == .taira: operation = try .swap(Self.swap(body, irohaHash: irohaHash))
        default: throw IrohaTransactionReviewError.unsupported
        }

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
            let assetID = try limit.field().assetDefinition()
            let amount = try limit.field().quantity()
            try limit.finish()
            decoded.append(.init(component: kind == 0 ? "Nexus" : "Pipeline gas", assetID: assetID, amount: amount))
        }
        try limits.finish()
        feeLimits = decoded
        gasLimit = try fee.field().option()?.number(8)
        if gasLimit == 0 { throw IrohaTransactionReviewError.invalid }
        if case .swap = operation, gasLimit == nil { throw IrohaTransactionReviewError.invalid }
        try fee.finish()
        guard try tx.field().number(8) == 0, try tx.field().data == Data([0]) else {
            throw IrohaTransactionReviewError.unsupported
        }
        try tx.finish()
        self.network = network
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

    private static func swap(_ body: ReviewBytes, irohaHash: (Data) throws -> Data) throws -> Swap {
        var call = body
        let contract = try call.field().string()
        guard Self.isContractAddress(contract) else { throw IrohaTransactionReviewError.invalid }
        let codeHash = try call.field().data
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
        let amountIn = try atoms.field().numericAtom(quantity: true, hash: irohaHash)
        let direction = try atoms.field().numericAtom(quantity: false, hash: irohaHash)
        let minimumOut = try atoms.field().numericAtom(quantity: true, hash: irohaHash)
        guard amountIn != "0", minimumOut != "0", ["0", "1"].contains(direction) else {
            throw IrohaTransactionReviewError.invalid
        }
        try atoms.finish()
        return Swap(contract: contract, codeHash: codeHash, amountIn: amountIn, inputIsBase: direction == "1", minimumOut: minimumOut)
    }

    /// The transaction's only instruction.
    private static func instruction(_ body: ReviewBytes, network: IrohaConnectNetwork, sender: Data) throws -> Operation {
        var items = body
        guard try items.word(8) == 1 else { throw IrohaTransactionReviewError.unsupported }
        var instruction = try items.field()
        try items.finish()
        let name = try instruction.field().string()
        var content = try instruction.field()
        try instruction.finish()
        switch name {
        case "iroha.transfer": return try .transfer(transfer(content.countedBytes(), network: network, sender: sender))
        case "iroha.instruction.v1::sccp::RecordSccpMessage" where network == .taira: return try .bridge(bridge(content.countedBytes()))
        default: throw IrohaTransactionReviewError.unsupported
        }
    }

    /// The route from Taira to the TON testnet, which carries Taira's XOR. Every other route is refused: its
    /// currency, its network and the form of its addresses differ.
    private static func bridge(_ framed: ReviewBytes) throws -> Bridge {
        var message = try framed.frame(schema: "f126bbb2dfdc572548752e32de11607f", flags: 2)
        guard try message.field().number(4) == 69 else { throw IrohaTransactionReviewError.unsupported } // SccpNetworkV1::TonTestnet
        let revision = try message.field().number(4)
        let amount = try message.field().quantity()
        var recipient = try message.field()
        let account = try recipient.countedBytes().data
        try message.finish()
        // The bridge counts in 10^-9 XOR and pays only accounts of TON's workchain 0, which it writes as four zero bytes.
        let decimals = amount.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        guard revision > 0, decimals <= 9, account.count == 36, account.prefix(4).allSatisfy({ $0 == 0 }),
              account.suffix(32).contains(where: { $0 != 0 }) else { throw IrohaTransactionReviewError.invalid }
        return Bridge(destination: .testnet, recipient: TonNetwork.testnet.address(accountID: account.suffix(32)),
                      amount: amount, routeRevision: UInt32(revision))
    }

    private static func transfer(_ framed: ReviewBytes, network: IrohaConnectNetwork, sender: Data) throws -> Transfer {
        let frame = try framed.frame(schema: "a4174c78d6341f8f98fc2adae8ed67b9", flags: 2)
        var transfer = try frame.variant(2) // TransferBox::Asset
        var source = try transfer.field()
        guard try source.field().accountID(on: network) == sender else { throw IrohaTransactionReviewError.accountMismatch }
        let assetID = try source.field().assetDefinition()
        var scope = try source.field()
        let dataspace: UInt64?
        switch try scope.word(4) {
        case 0: dataspace = nil
        case 1: dataspace = try scope.field().number(8)
        default: throw IrohaTransactionReviewError.unsupported
        }
        try scope.finish()
        try source.finish()
        let amount = try transfer.field().quantity()
        let recipient = try network.accountAddress(accountID: transfer.field().accountID(on: network))
        try transfer.finish()
        return Transfer(recipient: recipient, assetID: assetID, amount: amount, dataspaceID: dataspace)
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
    /// The ID of an Ed25519 account in the bytes its address holds. Data model 4 writes a controller with the key, data
    /// model 5 the ID itself.
    func accountID(on network: IrohaConnectNetwork) throws -> Data {
        if network.hasCommittedAccounts {
            var reader = self
            guard try reader.word(8) == UInt64(IrohaAccountID.byteCount) else { throw IrohaTransactionReviewError.invalid }
            let id = try reader.bytes(IrohaAccountID.byteCount)
            try reader.finish()
            guard let account = try? IrohaAddressCodec.parseAccountID([UInt8](id)) else { throw IrohaTransactionReviewError.invalid }
            guard account.accountClass == .single, account.algorithm == .ed25519 else { throw IrohaTransactionReviewError.unsupported }
            return id
        }
        var controller = try variant(0)
        guard try controller.word(8) == 33 else { throw IrohaTransactionReviewError.unsupported }
        let taggedKey = try controller.byteFields(33)
        try controller.finish()
        guard taggedKey.first == 0 else { throw IrohaTransactionReviewError.unsupported }
        return try network.accountID(publicKey: Data(taggedKey.dropFirst()))
    }
    func assetDefinition() throws -> String {
        var reader = self
        let bytes = try reader.byteFields(16)
        try reader.finish()
        guard let assetID = IrohaAssetDefinition.encode(uuidBytes: bytes) else { throw IrohaTransactionReviewError.invalid }
        return assetID
    }
    func quantity() throws -> String {
        var reader = self
        var value = try reader.field()
        let digits = try value.mantissa()
        try value.finish()
        let scale = try reader.field().number(4)
        try reader.finish()
        let amount = try Self.decimal(digits, scale: scale)
        guard amount != "0" else { throw IrohaTransactionReviewError.invalid }
        return amount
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
        guard noritoChecksum(payload) == checksum else { throw IrohaTransactionReviewError.invalid }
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
