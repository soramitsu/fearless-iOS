import BigInt
import Foundation
import WalletCore

/// Describes the arguments actually present in calldata. A selector alone cannot authenticate the target contract.
public struct EthereumCallReview: Equatable, Sendable {
    public struct Field: Equatable, Sendable {
        public let label, value: String
        init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }
    public let title: String
    public let fields: [Field]
    public let caution: String?
    public let isOpaque: Bool

    static func amount(_ units: String, token: String, assets: [Asset]) -> String {
        let asset = assets.first {
            if case let .erc20(contract) = $0.kind { return contract.lowercased() == token.lowercased() }
            return false
        }
        if let asset, let amount = TokenAmount(units: units, decimals: asset.decimals) {
            return amount.plainString + " " + asset.symbol
        }
        return units + " base units"
    }

    init(_ tx: EVMWebsiteTransactionReview, assets: [Asset]) {
        let catalog = assets.filter { $0.id.chainID == tx.chainID }
        do {
            if let wrapped = Self.nativeWrappers[tx.chainID], tx.to.lowercased() == wrapped.contract {
                let selector = tx.data.prefix(10).lowercased()
                if selector == "0x095ea7b3" || selector == "0xa9059cbb" {
                    guard tx.valueWei == "0" else { throw ABIError.invalid }
                } else {
                    self = try Self.wrappedNative(tx, symbol: wrapped.symbol, selector: selector)
                    return
                }
            }
            if tx.data == "0x" {
                self.init(title: "Send native currency", fields: [.init("Recipient", tx.to)])
                return
            }
            let decoder = EthereumCallDecoder(sender: tx.from, target: tx.to, nativeSymbol: tx.nativeSymbol,
                                              nativeDecimals: tx.nativeDecimals, assets: catalog)
            self = try decoder.decode(tx.data)
        } catch {
            self.init(title: "Contract interaction", fields: [.init("Function selector", String(tx.data.prefix(10)))],
                      caution: "Fearless could not decode all actions. This contract can move assets or change permissions. Inspect the contract and calldata before signing.", isOpaque: true)
        }
    }

    // WETH9 deployments used by the Uniswap SDK on the EVM networks in the Mac catalog.
    private static let nativeWrappers: [ChainID: (contract: String, symbol: String)] = [
        "eip155:1": ("0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2", "WETH"),
        "eip155:56": ("0xbb4cdb9cbd36b01bd1cbaebf2de08d9173bc095c", "WBNB"),
        "eip155:137": ("0x0d500b1d8e8ef31e21c99d1db9a6444d3adf1270", "WPOL"),
        "eip155:11155111": ("0xfff9976782d46cc05630d1f6ebab18b2324d6b14", "WETH")
    ]

    // Only a direct call binds the wrapper, msg.value and recipient to this envelope.
    private static func wrappedNative(_ tx: EVMWebsiteTransactionReview, symbol: String, selector: String) throws -> Self {
        let withdraw = selector == "0x2e1a7d4d"
        let units: String
        if withdraw {
            guard tx.valueWei == "0", tx.data.utf8.count == 74,
                  let amount = BigUInt(String(tx.data.dropFirst(10)), radix: 16) else { throw ABIError.invalid }
            units = String(amount)
        } else {
            guard tx.data == "0x" || (selector == "0xd0e30db0" && tx.data.utf8.count == 10) else { throw ABIError.invalid }
            units = tx.valueWei
        }
        guard let amount = TokenAmount(units: units, decimals: 18) else { throw ABIError.invalid }
        let spend = withdraw ? symbol : tx.nativeSymbol
        let receive = withdraw ? tx.nativeSymbol : symbol
        return .init(title: withdraw ? "Unwrap " + symbol : "Wrap " + tx.nativeSymbol,
                     fields: [.init("You spend", amount.plainString + " " + spend),
                              .init("You receive", amount.plainString + " " + receive),
                              .init("Recipient", tx.from), .init("Wrapper contract", tx.to)])
    }

    init(title: String, fields: [Field], caution: String? = nil, isOpaque: Bool = false) {
        self.isOpaque = isOpaque
        self.title = title
        self.fields = fields
        self.caution = caution
    }
}

private enum ABIError: Error { case invalid }

/// Reads ABI offsets relative to the tuple that contains them, with checked bounds at each level.
private struct ABI {
    let bytes: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes }

    func tail(_ offset: Int) throws -> ABI {
        guard (0...bytes.count).contains(offset) else { throw ABIError.invalid }
        return ABI(bytes.dropFirst(offset))
    }

    func word(_ index: Int) throws -> ArraySlice<UInt8> {
        guard index >= 0, index < bytes.count / 32 else { throw ABIError.invalid }
        return bytes.dropFirst(index * 32).prefix(32)
    }

    func uint(_ index: Int) throws -> BigUInt { try BigUInt(Data(word(index))) }

    func integer(_ index: Int, max: Int) throws -> Int {
        let n = try uint(index)
        guard n <= max else { throw ABIError.invalid }
        return Int(n)
    }

    func address(_ index: Int) throws -> String {
        let w = try word(index)
        guard w.prefix(12).allSatisfy({ $0 == 0 }) else { throw ABIError.invalid }
        return Self.hex(w.suffix(20))
    }

    static func hex(_ bytes: ArraySlice<UInt8>) -> String {
        "0x" + bytes.map { String(format: "%02x", $0) }.joined()
    }

    func dynamic(_ index: Int, head: Int) throws -> ABI {
        let offset = try integer(index, max: bytes.count)
        guard offset >= head * 32, offset.isMultiple(of: 32) else { throw ABIError.invalid }
        return try tail(offset)
    }

    func blob(_ index: Int, head: Int) throws -> ArraySlice<UInt8> {
        let a = try dynamic(index, head: head)
        let size = try a.integer(0, max: max(0, a.bytes.count - 32))
        return a.bytes.dropFirst(32).prefix(size)
    }

    func blobs(_ index: Int, head: Int) throws -> [ArraySlice<UInt8>] {
        let array = try dynamic(index, head: head)
        let n = try array.integer(0, max: 32)
        let tuple = try array.tail(32)
        return try (0..<n).map { try tuple.blob($0, head: n) }
    }

    func path(_ index: Int, head: Int) throws -> [String] {
        let array = try dynamic(index, head: head)
        let n = try array.integer(0, max: 32)
        guard n >= 2 else { throw ABIError.invalid }
        return try (1...n).map { try array.address($0) }
    }
}

private struct EthereumCallDecoder {
    typealias Field = EthereumCallReview.Field
    static var routerBalance: BigUInt { BigUInt(1) << 255 }
    static let zeroAddress = "0x" + String(repeating: "0", count: 40)
    let sender, target, nativeSymbol: String
    let nativeDecimals: Int
    let assets: [Asset]

    func decode(_ hex: String) throws -> EthereumCallReview {
        guard hex.hasPrefix("0x"), hex.utf8.count >= 10, hex.utf8.count.isMultiple(of: 2) else { throw ABIError.invalid }
        let chars = Array(hex.dropFirst(2).utf8)
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(decoding: chars[i...i+1], as: UTF8.self), radix: 16) else { throw ABIError.invalid }
            bytes.append(byte)
        }
        var remaining = 64
        return try decode(bytes[...], depth: 0, remaining: &remaining)
    }

    private func decode(_ bytes: ArraySlice<UInt8>, depth: Int, remaining: inout Int) throws -> EthereumCallReview {
        guard depth <= 2, bytes.count >= 4, remaining > 0 else { throw ABIError.invalid }
        remaining -= 1
        let selector = ABI.hex(bytes.prefix(4))
        let args = ABI(bytes.dropFirst(4))
        switch selector {
        case "0x095ea7b3", "0xa9059cbb":
            guard args.bytes.count == 64 else { throw ABIError.invalid }
            let approval = selector == "0x095ea7b3", who = try args.address(0), limit = try args.uint(1)
            let unlimited = approval && limit == (BigUInt(1) << 256) - 1
            var rows = [Field("Token contract", target), Field(approval ? "Spender" : "Recipient", who)]
            rows.append(Field(approval ? "Allowance" : "Amount", unlimited ? "Unlimited" : amount(limit, token: target)))
            let unknownToken = !assets.contains { if case let .erc20(contract) = $0.kind { return contract.lowercased() == target.lowercased() }; return false }
            let warning = unlimited ? "This spender can use your current and future token balance until you revoke the allowance." :
                approval && unknownToken ? "For an ERC-721 contract the approval applies to the token ID shown in base units." : nil
            return .init(title: approval ? "Token approval" : "Token transfer", fields: rows, caution: warning)
        case "0x2b67b570", "0x87517c45":
            guard target.lowercased() == EVMPermit2Allowance.verifyingContract else { throw ABIError.invalid }
            let signed = selector == "0x2b67b570"
            let token = try args.address(signed ? 1 : 0), spender = try args.address(signed ? 5 : 1)
            let limit = try args.uint(2), expiration = try args.uint(3)
            guard limit.bitWidth <= 160, expiration.bitWidth <= 48 else { throw ABIError.invalid }
            var rows = [Field("Token contract", token), Field("Spender", spender),
                        Field("Allowance", limit == (BigUInt(1) << 160) - 1 ? "Unlimited" : amount(limit, token: token)),
                        Field("Allowance expiry (Unix timestamp)", String(expiration))]
            if signed {
                _ = try args.blob(7, head: 8)
                rows += try [Field("Token owner", args.address(0)), Field("Permit nonce", String(args.uint(4))), Field("Deadline", String(args.uint(6)))]
            }
            return .init(title: "Grant Permit2 allowance", fields: rows)
        case "0xa22cb465":
            guard args.bytes.count == 64 else { throw ABIError.invalid }
            let enabled = try args.integer(1, max: 1) == 1
            return try .init(title: enabled ? "Approve collection operator" : "Revoke collection operator",
                             fields: [Field("Collection", target), Field("Operator", args.address(0))],
                             caution: enabled ? "The operator can transfer every token you own in this collection." : nil)
        case "0x38ed1739", "0x8803dbee", "0x18cbafe5", "0x4a25d94a", "0x5c11d795", "0x791ac947", "0x7ff36ab5", "0xfb3bdb41", "0xb6f9de95":
            let nativeIn = ["0x7ff36ab5", "0xfb3bdb41", "0xb6f9de95"].contains(selector)
            let out = ["0x8803dbee", "0x4a25d94a", "0xfb3bdb41"].contains(selector)
            let i = nativeIn ? 1 : 2, path = try args.path(i, head: i + 3)
            var fields = try swap(path: path, recipient: args.address(i + 1))
            if !nativeIn { fields.append(try Field(out ? "Maximum input" : "Input", amount(args.uint(out ? 1 : 0), token: path[0]))) }
            fields.append(try Field(out ? "Output" : "Minimum output", amount(args.uint(nativeIn ? 0 : out ? 0 : 1), token: path[path.count-1])))
            fields.append(try Field("Deadline", String(args.uint(i + 2))))
            if nativeIn { fields.append(Field("Pay with", nativeSymbol + " (native value)")) }
            if ["0x18cbafe5", "0x4a25d94a", "0x791ac947"].contains(selector) { fields.append(Field("Receive as", nativeSymbol + " (unwrapped)")) }
            return .init(title: "Swap · V2 router", fields: fields)
        case "0x414bf389", "0x04e45aaf", "0xdb3e2198", "0x5023b4df":
            let deadline = ["0x414bf389", "0xdb3e2198"].contains(selector)
            let out = ["0xdb3e2198", "0x5023b4df"].contains(selector), i = deadline ? 5 : 4
            guard args.bytes.count == (i + 3) * 32 else { throw ABIError.invalid }
            let path = try [args.address(0), args.address(1)]
            let encodedRecipient = try args.address(3)
            let destination = deadline ? (encodedRecipient == Self.zeroAddress ? target + " (router)" : encodedRecipient) : recipient(encodedRecipient)
            var fields = swap(path: path, recipient: destination)
            let input = try args.uint(out ? i + 1 : i)
            let displayedInput = !deadline && !out && input.isZero ? "Entire router token balance" : amount(input, token: path[0])
            let priceLimit = try args.uint(i + 2)
            let partial = out && !priceLimit.isZero
            fields += try [Field(out ? "Maximum input" : "Input", displayedInput),
                           Field(out ? (partial ? "Requested output (may partially fill)" : "Output") : "Minimum output", amount(args.uint(out ? i : i+1), token: path[1])),
                           Field("Pool fee (millionths)", String(args.uint(2))), Field("Price limit (sqrtPriceX96)", String(args.uint(i+2)))]
            if deadline { fields.append(try Field("Deadline", String(args.uint(4)))) }
            return .init(title: "Swap · V3 router", fields: fields)
        case "0x07ed2379", "0x12aa3caf": // AggregationRouter swap, with opaque executor instructions
            let source = try args.address(1), destination = try args.address(2)
            let rawRecipient = try args.address(4), flags = try args.uint(7)
            var rows = swap(path: [source, destination], recipient: rawRecipient == Self.zeroAddress ? sender : rawRecipient)
            let label = flags & 1 == 1 ? "Minimum output for full input" : "Minimum output"
            rows += try [Field("Maximum input", amount(args.uint(5), token: source)), Field(label, amount(args.uint(6), token: destination)),
                         Field("Input receiver", args.address(3)), Field("Executor", args.address(0)), Field("Flags", String(args.uint(7)))]
            let tail = selector == "0x12aa3caf" ? 9 : 8
            _ = try args.blob(tail, head: tail + 1)
            if tail == 9 { _ = try args.blob(8, head: 10) }
            return .init(title: "Aggregator swap", fields: rows, caution: "The executor instructions and any embedded permissions require calldata review.", isOpaque: true)
        case "0x3593564c", "0x24856bc3":
            let head = selector == "0x3593564c" ? 3 : 2
            let commands = try args.blob(0, head: head), inputs = try args.blobs(1, head: head)
            guard !commands.isEmpty, commands.count == inputs.count else { throw ABIError.invalid }
            var fields = [Field]()
            for (command, input) in zip(commands, inputs) {
                guard command & 0x40 == 0, remaining > 0 else { throw ABIError.invalid }
                remaining -= 1
                fields += try universal(command & 0x3f, ABI(input))
                if command & 0x80 != 0 { fields.append(Field("Failure handling", "This command may fail while later commands continue.")) }
            }
            if head == 3 { fields.append(try Field("Deadline", String(args.uint(2)))) }
            return .init(title: "Universal Router commands", fields: fields)
        case "0xac9650d8", "0x5ae401dc":
            let head = selector == "0xac9650d8" ? 1 : 2
            let calls = try args.blobs(head - 1, head: head)
            guard !calls.isEmpty else { throw ABIError.invalid }
            var rows = [Field]()
            var opaque = false
            for (i, call) in calls.enumerated() {
                let nested = try decode(call, depth: depth + 1, remaining: &remaining)
                rows.append(Field("Call \(i + 1)", nested.title))
                rows += nested.fields
                opaque = opaque || nested.isOpaque
                if let warning = nested.caution { rows.append(Field("Review carefully", warning)) }
            }
            if head == 2 { rows.append(try Field("Deadline", String(args.uint(0)))) }
            return .init(title: "Router multicall", fields: rows, isOpaque: opaque)
        default: throw ABIError.invalid
        }
    }

    private func amount(_ n: BigUInt, token: String) -> String { EthereumCallReview.amount(String(n), token: token, assets: assets) }

    private func swap(path: [String], recipient: String) -> [Field] {
        [Field("Input token", path[0]), Field("Output token", path[path.count-1]), Field("Recipient", recipient)]
    }

    private func recipient(_ raw: String) -> String {
        switch raw {
        case "0x0000000000000000000000000000000000000001": return sender
        case "0x0000000000000000000000000000000000000002": return target + " (router)"
        default: return raw
        }
    }

    private func v4Currency(_ address: String) -> String {
        address == Self.zeroAddress ? nativeSymbol + " (native currency)" : address
    }

    private func v4Amount(_ n: BigUInt, currency: String) -> String {
        if currency == Self.zeroAddress, let value = TokenAmount(units: String(n), decimals: nativeDecimals) {
            return value.plainString + " " + nativeSymbol
        }
        return amount(n, token: currency)
    }

    /// Uniswap V4 ExactInputParams. Each PathKey occupies six words when hooks and
    /// hook data are empty. Accept only offsets matching that canonical layout.
    private func v4ExactInput(_ args: ABI) throws -> [Field] {
        guard try args.uint(0) == 32 else { throw ABIError.invalid }
        let tuple = try args.tail(32)
        let start = try tuple.integer(1, max: 160)
        guard start == 128 || start == 160 else { throw ABIError.invalid }
        let hasPrices = start == 160
        let path = try tuple.tail(start)
        let count = try path.integer(0, max: 8)
        guard count > 0 else { throw ABIError.invalid }
        let entries = try path.tail(32)
        let pathEnd = start + (1 + count * 7) * 32
        var prices = [BigUInt]()
        if hasPrices {
            guard try tuple.uint(2) == BigUInt(pathEnd) else { throw ABIError.invalid }
            let array = try tuple.tail(pathEnd)
            let n = try array.integer(0, max: count)
            guard (n == 0 || n == count), array.bytes.count == (n + 1) * 32 else { throw ABIError.invalid }
            prices = try (0..<n).map { try array.uint($0 + 1) }
        } else {
            guard tuple.bytes.count == pathEnd else { throw ABIError.invalid }
        }
        let input = try tuple.address(0)
        var currency = input
        var hops = [Field]()
        for i in 0..<count {
            let offset = (count + i * 6) * 32
            guard try entries.uint(i) == BigUInt(offset) else { throw ABIError.invalid }
            let key = try entries.tail(offset)
            let next = try key.address(0), fee = try key.integer(1, max: 1_000_000)
            guard next != currency, try key.integer(2, max: 32_767) > 0, try key.address(3) == Self.zeroAddress,
                  try key.uint(4) == 160, try key.uint(5) == 0 else { throw ABIError.invalid }
            hops.append(Field("Hop \(i + 1)", v4Currency(currency) + " → " + v4Currency(next)))
            hops.append(Field("Pool fee (millionths)", String(fee)))
            if !prices.isEmpty { hops.append(Field("Minimum hop price (×10³⁶)", String(prices[i]))) }
            currency = next
        }
        let inputAmount = try tuple.uint(hasPrices ? 3 : 2), minimum = try tuple.uint(hasPrices ? 4 : 3)
        guard inputAmount.bitWidth <= 128, minimum.bitWidth <= 128 else { throw ABIError.invalid }
        return [Field("Action", "V4 exact-input swap"), Field("Input token", v4Currency(input)), Field("Output token", v4Currency(currency)),
                Field("Input", inputAmount.isZero ? "Entire available pool credit" : v4Amount(inputAmount, currency: input)),
                Field("Minimum output", v4Amount(minimum, currency: currency))] + hops
    }

    private func v4(_ action: UInt8, _ args: ABI) throws -> [Field] {
        switch action {
        case 0x07:
            return try v4ExactInput(args)
        case 0x06, 0x08: // SWAP_EXACT_IN_SINGLE / SWAP_EXACT_OUT_SINGLE
            let tuple = try args.dynamic(0, head: 1)
            let zeroForOne = try tuple.integer(5, max: 1) == 1
            let a = try tuple.address(0), b = try tuple.address(1), out = action == 0x08
            let input = zeroForOne ? a : b, output = zeroForOne ? b : a
            // v2.0 has nine head words; v2.1 adds a minimum hop price before hook data.
            // Accept only a canonical empty hook payload. Other hooks need calldata review.
            guard try tuple.address(4) == "0x" + String(repeating: "0", count: 40) else { throw ABIError.invalid }
            let legacy = tuple.bytes.count == 10 * 32
            let slot = legacy ? 8 : 9
            guard tuple.bytes.count == (slot + 2) * 32,
                  try tuple.uint(slot) == BigUInt((slot + 1) * 32), try tuple.blob(slot, head: slot + 1).isEmpty else { throw ABIError.invalid }
            let inputAmount = try tuple.uint(out ? 7 : 6), outputAmount = try tuple.uint(out ? 6 : 7)
            var rows = try [Field("Action", "V4 single-pool swap"), Field("Input token", input), Field("Output token", output),
                            Field(out ? "Maximum input" : "Input", !out && inputAmount.isZero ? "Entire available pool credit" : amount(inputAmount, token: input)),
                            Field(out ? "Output" : "Minimum output", out && outputAmount.isZero ? "Entire outstanding pool debt" : amount(outputAmount, token: output)),
                            Field("Pool fee (millionths)", String(tuple.uint(2)))]
            if !legacy { rows.append(try Field("Minimum hop price (×10³⁶)", String(tuple.uint(8)))) }
            return rows
        case 0x0c, 0x0f: // SETTLE_ALL / TAKE_ALL
            guard args.bytes.count == 64 else { throw ABIError.invalid }
            let token = try args.address(0)
            return try [Field("Action", action == 0x0c ? "Pay outstanding pool balance" : "Receive remaining pool balance"),
                        Field("Token", v4Currency(token)), Field(action == 0x0c ? "Maximum payment" : "Minimum received", v4Amount(args.uint(1), currency: token)),
                        Field(action == 0x0c ? "Paid by" : "Recipient", action == 0x0c && token == Self.zeroAddress ? target + " (router native balance)" : sender)]
        case 0x0b, 0x0e: // SETTLE / TAKE
            guard args.bytes.count == 96 else { throw ABIError.invalid }
            let token = try args.address(0), pay = action == 0x0b
            let who = try pay ? (args.integer(2, max: 1) == 1 ? sender : target) : recipient(args.address(1))
            let value = try args.uint(pay ? 1 : 2)
            return [Field("Action", pay ? "Settle pool payment" : "Receive from pool"), Field("Token", v4Currency(token)),
                    Field(pay ? "Paid by" : "Recipient", pay && token == Self.zeroAddress ? target + " (router native balance)" : who),
                    Field("Amount", value.isZero ? (pay ? "Entire outstanding pool debt" : "Entire available pool credit") :
                        pay && value == Self.routerBalance ? "Entire router token balance" : v4Amount(value, currency: token))]
        default: throw ABIError.invalid
        }
    }

    private func universal(_ command: UInt8, _ args: ABI) throws -> [Field] {
        switch command {
        case 0x00, 0x01, 0x08, 0x09:
            let v3 = command < 2, out = command == 1 || command == 9
            let path: [String]
            if v3 {
                let packed = try args.blob(3, head: 5)
                guard packed.count >= 43, (packed.count - 20).isMultiple(of: 23) else { throw ABIError.invalid }
                let tokens = stride(from: 0, to: packed.count, by: 23).map { ABI.hex(packed.dropFirst($0).prefix(20)) }
                path = out ? Array(tokens.reversed()) : tokens
            } else { path = try args.path(3, head: 5) }
            var rows = try swap(path: path, recipient: recipient(args.address(0)))
            let input = try args.uint(out ? 2 : 1), paidIn = !v3 && !out && input.isZero
            let displayed = paidIn ? "Tokens already paid into the pair" : v3 && !out && input == Self.routerBalance ? "Entire router token balance" : amount(input, token: path[0])
            let payer = try args.integer(4, max: 1) == 1 ? sender : target + " (router)"
            rows += try [Field(out ? "Maximum input" : "Input", displayed),
                         Field(out ? "Output" : "Minimum output", amount(args.uint(out ? 1 : 2), token: path[path.count-1])),
                         Field("Paid by", paidIn ? "Prepaid pair balance" : payer)]
            return rows
        case 0x02: // Permit2 transferFrom
            let token = try args.address(0)
            return try [Field("Action", "Spend a Permit2 allowance"), Field("Token", token),
                        Field("Recipient", recipient(args.address(1))), Field("Amount", amount(args.uint(2), token: token))]
        case 0x0a: // PermitSingle and its signature
            _ = try args.blob(6, head: 7)
            let token = try args.address(0), limit = try args.uint(1)
            guard limit.bitWidth <= 160, try args.uint(2).bitWidth <= 48, try args.uint(3).bitWidth <= 48 else { throw ABIError.invalid }
            return try [Field("Action", "Grant Permit2 spending allowance"), Field("Token", token), Field("Spender", args.address(4)),
                        Field("Allowance", limit == (BigUInt(1) << 160) - 1 ? "Unlimited" : amount(limit, token: token)),
                        Field("Allowance expiry (Unix timestamp)", String(args.uint(2))), Field("Permit nonce", String(args.uint(3))),
                        Field("Deadline", String(args.uint(5)))]
        case 0x10:
            let actions = try args.blob(0, head: 2), inputs = try args.blobs(1, head: 2)
            guard actions.count == inputs.count, !actions.isEmpty else { throw ABIError.invalid }
            return try zip(actions, inputs).flatMap { try v4($0, ABI($1)) }
        case 0x04, 0x05, 0x06:
            let token = try args.address(0), qty = try args.uint(2)
            let entire = command == 5 && token != Self.zeroAddress && qty == Self.routerBalance
            return try [Field("Action", command == 4 ? "Sweep remaining tokens" : command == 5 ? "Transfer tokens" : "Pay portion of balance"),
                        Field("Token", token), Field("Recipient", recipient(args.address(1))),
                        Field(command == 4 ? "Minimum received" : command == 5 ? "Amount" : "Basis points", command == 6 ? String(qty) : entire ? "Entire router token balance" : amount(qty, token: token))]
        case 0x0b, 0x0c:
            let qty = try args.uint(1)
            return try [Field("Action", command == 0x0b ? "Wrap native currency" : "Unwrap entire router wrapped balance"),
                        Field("Recipient", recipient(args.address(0))), Field(command == 0x0b ? "Amount (base units)" : "Minimum amount (base units)",
                            command == 0x0b && qty == Self.routerBalance ? "Entire router native balance" : String(qty))]
        default: throw ABIError.invalid
        }
    }
}
