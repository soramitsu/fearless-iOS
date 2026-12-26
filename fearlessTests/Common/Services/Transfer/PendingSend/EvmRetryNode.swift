import BigInt
import Foundation
import Web3
import XCTest
@testable import fearless

/// One EVM node held in memory: a pool keyed by nonce, mined transactions with receipts, and the ways a broadcast
/// can end. Whatever the wallet broadcasts is kept, so a test can count the payments that could land.
final class EvmRetryNode: Web3Provider {
    enum Broadcast {
        /// Enters the pool; the hash comes back.
        case accept
        /// Enters the pool, but the reply is lost: a timeout or a dropped connection.
        case acceptAndLoseReply
        /// Enters the pool, and the node answers with a JSON-RPC error anyway.
        case acceptAndAnswer(code: Int, message: String)
        /// Refused with a JSON-RPC error; nothing enters the pool.
        case refuse(code: Int, message: String)
    }

    struct Transaction: Equatable {
        let hash: String
        let nonce: BigUInt
        let to: String
        let value: BigUInt
        let data: [UInt8]
        /// An EIP-1559 envelope; otherwise legacy.
        var typed = false
        var gasLimit: BigUInt = 0
        /// The legacy gas price; nil in an EIP-1559 envelope.
        var gasPrice: BigUInt?
        var maxFeePerGas: BigUInt?
        var maxPriorityFeePerGas: BigUInt?
    }

    /// How `eth_getTransactionByHash` answers about a transaction it holds.
    enum TransactionLookup {
        /// With its fee fields, as nodes answer.
        case answer
        /// Without any fee field.
        case withoutFees
        /// With a JSON-RPC failure.
        case fail
    }

    enum Failure: Error {
        case lostReply
        case lookupFailed
        case unexpected(String)
    }

    static let gasPrice = "0x64"

    private let lock = NSLock()
    private var minedCount: UInt64
    private var pool: [BigUInt: Transaction] = [:]
    private var receipts: [String: Bool] = [:]
    private var mined: [Transaction] = []
    private var sent: [Transaction] = []
    private var methods: [String] = []
    private var plannedBroadcasts: [Broadcast] = []
    private var currentGasPrice = EvmRetryNode.gasPrice
    /// Another app's transactions of the account that wait in the pools, at the nonces after the mined ones.
    var waitingElsewhere: UInt64 = 0
    var failNonceLookup = false
    var failReceiptLookup = false
    /// So many of the next receipts are asked of a node behind the one that counts the mined transactions, or of one
    /// that pruned them: they come back empty.
    var missingReceiptAnswers = 0
    /// Runs in place of each wait between two reads of the receipts.
    var duringReceiptWait: (() throws -> Void)?
    private(set) var receiptWaits: [TimeInterval] = []
    /// False on a chain without EIP-1559 fees: `eth_maxPriorityFeePerGas` fails.
    var supportsPriorityFee = true
    /// What `eth_estimateGas` answers.
    var gasEstimate = "0xfde8"
    var failGasEstimate = false
    var transactionLookup = TransactionLookup.answer

    init(minedCount: UInt64 = 7) {
        self.minedCount = minedCount
    }

    /// Every transaction the wallet broadcast, whatever the node did with it.
    var broadcasts: [Transaction] {
        lock.withLock { sent }
    }

    /// Mined transactions whose receipt says they succeeded: the payments that moved funds.
    var landed: [Transaction] {
        lock.withLock { mined.filter { receipts[$0.hash] == true } }
    }

    /// The methods asked for, with the block tag of each transaction count.
    var requests: [String] {
        lock.withLock { methods }
    }

    /// The app's reads of a missing receipt, without the time between them.
    var receiptReads: EvmReceiptReads {
        var reads = EvmReceiptReads.standard
        reads.sleep = { seconds in
            self.lock.withLock { self.receiptWaits.append(seconds) }
            try self.duringReceiptWait?()
        }
        return reads
    }

    func plan(_ broadcasts: Broadcast...) {
        lock.withLock { plannedBroadcasts.append(contentsOf: broadcasts) }
    }

    func setGasPrice(_ value: String) {
        lock.withLock { currentGasPrice = value }
    }

    /// Mines every pooled transaction in nonce order.
    func mineAll(succeeded: Bool = true) {
        lock.withLock {
            for nonce in pool.keys.sorted() {
                guard let transaction = pool[nonce] else { continue }
                mineLocked(transaction, succeeded: succeeded)
            }
            pool.removeAll()
        }
    }

    /// Mines one broadcast transaction, even one another replaced in this node's pool: another node may have kept it.
    func mine(hash: String, succeeded: Bool = true) {
        lock.withLock {
            guard let transaction = sent.first(where: { $0.hash == hash }) else { return }
            pool.removeValue(forKey: transaction.nonce)
            mineLocked(transaction, succeeded: succeeded)
        }
    }

    /// Another transaction from the same account takes the next nonce; the pool forgets everything.
    func useNextNonceElsewhere() {
        lock.withLock {
            pool.removeAll()
            minedCount += 1
        }
    }

    func dropPool() {
        lock.withLock { pool.removeAll() }
    }

    private func mineLocked(_ transaction: Transaction, succeeded: Bool) {
        receipts[transaction.hash] = succeeded
        mined.append(transaction)
        minedCount = max(minedCount, UInt64(transaction.nonce) + 1)
    }

    func send<Params, Result>(request: RPCRequest<Params>, response: @escaping Web3ResponseCompletion<Result>) {
        let params: [Any]
        do {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
            params = object?["params"] as? [Any] ?? []
        } catch {
            response(Web3Response(error: error))
            return
        }

        let outcome: Swift.Result<Any, Error> = lock.withLock {
            let tag = request.method == "eth_getTransactionCount" ? ":" + (params.last as? String ?? "") : ""
            methods.append(request.method + tag)
            return answerLocked(method: request.method, params: params)
        }

        switch outcome {
        case .success(is NSNull):
            // A `null` result, delivered as web3's providers deliver one.
            response(Web3Response<Result>(status: .failure(Web3Response<Result>.Error.emptyResponse)))
        case let .success(value):
            do {
                let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
                try response(Web3Response(status: .success(JSONDecoder().decode(Result.self, from: data))))
            } catch {
                response(Web3Response(error: error))
            }
        case let .failure(error):
            guard case let .rpc(code, message)? = error as? EvmRetryNodeRPCError else {
                response(Web3Response(error: error))
                return
            }
            do {
                // A node's JSON-RPC error, decoded as web3 decodes one from the wire.
                let json = try JSONSerialization.data(withJSONObject: ["code": code, "message": message])
                try response(Web3Response(error: JSONDecoder().decode(RPCResponse<Result>.Error.self, from: json)))
            } catch {
                response(Web3Response(error: error))
            }
        }
    }

    private func answerLocked(method: String, params: [Any]) -> Swift.Result<Any, Error> {
        switch method {
        case "eth_getTransactionCount":
            if failNonceLookup, params.last as? String == "latest" {
                return .failure(Failure.lookupFailed)
            }
            let count = params.last as? String == "pending" ? minedCount + waitingElsewhere + UInt64(pool.count) : minedCount
            return .success("0x" + String(count, radix: 16))
        case "eth_gasPrice":
            return .success(currentGasPrice)
        case "eth_maxPriorityFeePerGas":
            return supportsPriorityFee ? .success("0x3") : .failure(EvmRetryNodeRPCError.rpc(
                code: -32601,
                message: "the method eth_maxPriorityFeePerGas does not exist"
            ))
        case "eth_estimateGas":
            return failGasEstimate ? .failure(Failure.lookupFailed) : .success(gasEstimate)
        case "eth_getTransactionByHash":
            return transactionLocked(hash: (params.first as? String)?.lowercased() ?? "")
        case "eth_getTransactionReceipt":
            if failReceiptLookup {
                return .failure(Failure.lookupFailed)
            }
            guard missingReceiptAnswers == 0 else {
                missingReceiptAnswers -= 1
                return .success(NSNull())
            }
            guard let hash = (params.first as? String)?.lowercased(), let status = receipts[hash] else {
                return .success(NSNull())
            }
            return .success(Self.receipt(hash: hash, status: status))
        case "eth_sendRawTransaction":
            return broadcastLocked(hex: params.first as? String ?? "")
        default:
            return .failure(Failure.unexpected(method))
        }
    }

    /// A pooled or mined transaction as nodes describe it, or `null`.
    private func transactionLocked(hash: String) -> Swift.Result<Any, Error> {
        if transactionLookup == .fail {
            return .failure(Failure.lookupFailed)
        }
        let known = pool.values.first { $0.hash == hash } ?? mined.first { $0.hash == hash }
        guard let transaction = known else {
            return .success(NSNull())
        }
        var object: [String: Any] = [
            "hash": transaction.hash,
            "nonce": "0x" + String(transaction.nonce, radix: 16),
            "to": transaction.to,
            "value": "0x" + String(transaction.value, radix: 16),
            "gas": "0x" + String(transaction.gasLimit, radix: 16),
            "input": "0x" + transaction.data.map { String(format: "%02x", $0) }.joined(),
            "type": transaction.typed ? "0x2" : "0x0"
        ]
        guard transactionLookup == .answer else {
            return .success(object)
        }
        let hex: (BigUInt) -> String = { "0x" + String($0, radix: 16) }
        if transaction.typed {
            // Nodes also report a pending EIP-1559 transaction's fee cap as its gas price.
            object["gasPrice"] = transaction.maxFeePerGas.map(hex)
            object["maxFeePerGas"] = transaction.maxFeePerGas.map(hex)
            object["maxPriorityFeePerGas"] = transaction.maxPriorityFeePerGas.map(hex)
        } else {
            object["gasPrice"] = transaction.gasPrice.map(hex)
        }
        return .success(object)
    }

    private func broadcastLocked(hex: String) -> Swift.Result<Any, Error> {
        let transaction: Transaction
        do {
            transaction = try Self.decode(hex: hex)
        } catch {
            return .failure(error)
        }
        sent.append(transaction)

        if pool[transaction.nonce]?.hash == transaction.hash || receipts[transaction.hash] != nil {
            return .failure(EvmRetryNodeRPCError.rpc(code: -32000, message: "already known"))
        }

        let plan = plannedBroadcasts.isEmpty ? .accept : plannedBroadcasts.removeFirst()
        if case let .refuse(code, message) = plan {
            return .failure(EvmRetryNodeRPCError.rpc(code: code, message: message))
        }
        guard UInt64(transaction.nonce) >= minedCount else {
            return .failure(EvmRetryNodeRPCError.rpc(code: -32000, message: "nonce too low"))
        }
        pool[transaction.nonce] = transaction

        switch plan {
        case .accept:
            return .success(transaction.hash)
        case .acceptAndLoseReply:
            return .failure(Failure.lostReply)
        case let .acceptAndAnswer(code, message):
            return .failure(EvmRetryNodeRPCError.rpc(code: code, message: message))
        case .refuse:
            return .failure(Failure.unexpected("refuse"))
        }
    }

    static func decode(hex: String) throws -> Transaction {
        let envelope = try EthereumTransferEnvelope(hex: hex)
        let raw = try EthereumData(ethereumValue: .string(hex)).bytes
        var transaction = try Transaction(
            hash: Data(raw).keccak256().toHex(includePrefix: true),
            nonce: XCTUnwrap(envelope.nonce),
            to: envelope.destination(),
            value: XCTUnwrap(envelope.value),
            data: XCTUnwrap(envelope.data)
        )
        transaction.typed = envelope.typed
        transaction.gasLimit = try XCTUnwrap(envelope.gasLimit)
        if envelope.typed {
            transaction.maxPriorityFeePerGas = try envelope.number(2)
            transaction.maxFeePerGas = try envelope.number(3)
        } else {
            transaction.gasPrice = try envelope.number(1)
        }
        return transaction
    }

    private static func receipt(hash: String, status: Bool) -> [String: Any] {
        let block = "0x" + String(repeating: "cd", count: 32)
        return [
            "transactionHash": hash,
            "transactionIndex": "0x0",
            "blockHash": block,
            "blockNumber": "0x10",
            "cumulativeGasUsed": "0x5208",
            "gasUsed": "0x5208",
            "contractAddress": NSNull(),
            "logs": [Any](),
            "logsBloom": "0x" + String(repeating: "00", count: 256),
            "status": status ? "0x1" : "0x0"
        ]
    }
}

private enum EvmRetryNodeRPCError: Error {
    case rpc(code: Int, message: String)
}

/// The shared journal lives in the standard defaults: every test that sends starts and ends without a record.
enum EvmPendingSendTestJournal {
    static let key = "evm.pending_send_journal.v1"

    static func reset() {
        for suffix in ["", ".unreadable", ".unreadable_since"] {
            UserDefaults.standard.removeObject(forKey: key + suffix)
        }
    }

    /// Moves the scope's record into the past, as if its last copy had been signed `age` seconds ago.
    static func age(_ scope: String, by age: TimeInterval) throws {
        let record = try XCTUnwrap(PendingSendJournals.evm.record(for: scope))
        try PendingSendJournals.evm.save(
            EvmPendingSendRecord(
                hash: record.hash, nonce: record.nonce, intent: record.intent, recordedAt: Date(timeIntervalSinceNow: -age),
                earlierHashes: record.earlierHashes, cancelHashes: record.cancelHashes
            ),
            for: scope
        )
    }
}
