import BigInt
import Foundation
import SSFModels
import Web3
import WalletCore

struct EVMTransfer {
    let chain: UInt64
    var nonce: BigUInt
    var gas: BigUInt
    let feeCap: BigUInt
    let priority: BigUInt?
    let to: Data
    let value: BigUInt
    let input: Data

    var cost: BigUInt {
        gas * feeCap
    }

    // Bounds for the catalog's native transfers and ERC-20 transfer(address,uint256).
    static let maximumGas: BigUInt = 2_000_000
    static let maximumPrice: BigUInt = 10_000_000_000_000 // 10,000 gwei per gas

    static func gasLimit(estimate: BigUInt, hasData: Bool) throws -> BigUInt {
        guard estimate >= 21000, estimate <= maximumGas else {
            throw WalletError.network("Implausible gas estimate.")
        }
        let limit = hasData ? (estimate * 5 + 3) / 4 : estimate
        guard limit <= maximumGas else { throw WalletError.network("Gas limit exceeds the transfer bound.") }
        return limit
    }

    static func validatePrice(_ price: BigUInt) throws {
        guard price > 0, price <= maximumPrice else { throw WalletError.network("Implausible gas price.") }
    }

    func encode(signature: Data? = nil) throws -> Data {
        var fields: [RLPItem] = [.bigUInt(nonce)]
        if let priority {
            fields = [.bigUInt(BigUInt(chain)), .bigUInt(nonce), .bigUInt(priority)]
        }
        fields += [.bigUInt(feeCap), .bigUInt(gas), .bytes(Array(to)), .bigUInt(value), .bytes(Array(input))]
        if priority != nil {
            fields.append(.array([]))
        }
        if let signature {
            guard signature.count == 65, let parity = signature.last,
                  parity <= 1 else { throw WalletError.transferRejected("Invalid signature.") }
            let recoveryValue = priority == nil ? BigUInt(chain) * 2 + 35 + BigUInt(parity) : BigUInt(parity)
            fields += [
                .bigUInt(recoveryValue),
                .bigUInt(BigUInt(signature.prefix(32))),
                .bigUInt(BigUInt(signature.dropFirst(32).prefix(32)))
            ]
        } else if priority == nil {
            fields += [.bigUInt(BigUInt(chain)), 0, 0]
        }
        let prefix = priority == nil ? Data() : Data([2])
        return try prefix + Data(RLPEncoder().encode(.array(fields)))
    }
}

/// The nonce of an account's next transaction and the least it has to offer.
struct EVMSlot {
    let nonce: BigUInt
    var feeCap: BigUInt = 0
    var priority: BigUInt = 0
}

extension NetworkServices {
    /// The next free nonce, or that of the earlier payment whose place the
    /// transaction takes, as the user was told. A node that still holds the
    /// earlier one accepts another only at a price at least a tenth higher.
    func evmSlot(_ chain: ChainID, sender: String) async throws -> EVMSlot {
        guard let earlier = try await store.replaceableTransfers(on: chain, sender: sender).first,
              let nonce = earlier.slot?.evmNonce, let hash = earlier.item.hash else {
            return try await EVMSlot(nonce: Self.quantity(rpc(chain, "eth_getTransactionCount", [sender, "pending"])))
        }
        var slot = EVMSlot(nonce: BigUInt(nonce))
        if let held = try? await rpc(chain, "eth_getTransactionByHash", [hash]) as? [String: Any] {
            func raised(_ key: String) -> BigUInt { (held[key].flatMap { try? Self.quantity($0) } ?? 0) * 9 / 8 + 1 }
            slot.feeCap = max(raised("maxFeePerGas"), raised("gasPrice"))
            slot.priority = held["maxPriorityFeePerGas"] == nil ? slot.feeCap : raised("maxPriorityFeePerGas")
        }
        return slot
    }

    func evmQuote(
        _ request: TransferRequest,
        chain: Catalog.Network,
        sender: String,
        amount: BigUInt
    ) async throws -> EVMTransfer {
        guard let id = chain.evmID, amount.bitWidth <= 256 else { throw WalletError.unsupportedAsset }
        let native = request.assetID.isNative
        let target = native ? request.recipient : String(request.assetID.key.dropFirst(6))
        var input = Data()
        if !native {
            input = Data([0xA9, 0x05, 0x9C, 0xBB]) + Data(repeating: 0, count: 12)
            input += try Data(hexStringSSF: request.recipient)
            let bytes = amount.serialize()
            input += Data(repeating: 0, count: 32 - bytes.count) + bytes
        }
        let value = native ? amount : 0
        let tx = [
            "from": sender,
            "to": target,
            "value": "0x" + String(value, radix: 16),
            "data": input.toHex(includePrefix: true)
        ]
        async let next = evmSlot(chain.id, sender: sender)
        async let gas = Self.quantity(rpc(chain.id, "eth_estimateGas", [tx]))
        let feeCap: BigUInt
        let priority: BigUInt?
        let block = try await rpc(chain.id, "eth_getBlockByNumber", ["latest", false]) as? [String: Any]
        if id != 56 {
            guard let base = block?["baseFeePerGas"] else { throw WalletError.network("Missing EIP-1559 base fee.") }
            let tip = try await max(Self.quantity(rpc(chain.id, "eth_maxPriorityFeePerGas")), next.priority)
            priority = tip
            feeCap = try await max(2 * Self.quantity(base) + tip, next.feeCap)
        } else {
            priority = nil
            feeCap = try await max(Self.quantity(rpc(chain.id, "eth_gasPrice")), next.feeCap)
        }
        try EVMTransfer.validatePrice(feeCap)
        return try await EVMTransfer(
            chain: id,
            nonce: next.nonce,
            gas: EVMTransfer.gasLimit(estimate: gas, hasData: !input.isEmpty),
            feeCap: feeCap,
            priority: priority,
            to: Data(hexStringSSF: target),
            value: value,
            input: input
        )
    }

    func refresh(_ reviewed: EVMTransfer, chain: ChainID, sender: String) async throws -> EVMTransfer {
        if let tip = reviewed.priority {
            guard let block = try await rpc(chain, "eth_getBlockByNumber", ["latest", false]) as? [String: Any],
                  let base = block["baseFeePerGas"] else { throw WalletError.network("Missing current base fee.") }
            guard try Self.quantity(base) + tip <= reviewed.feeCap else {
                throw WalletError.transferRejected("Base fee plus the reviewed tip exceeds the fee cap. Review again.")
            }
        }
        var tx = reviewed
        tx.nonce = try await Self.quantity(rpc(chain, "eth_getTransactionCount", [sender, "pending"]))
        return tx
    }
}
