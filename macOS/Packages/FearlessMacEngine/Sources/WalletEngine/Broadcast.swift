import Foundation
import SSFUtils
import WalletCore

struct TrackingSchedule {
    var evmDeadline: TimeInterval = 1800
    var substrateDeadline: TimeInterval = 900
    var bitcoinDeadline: TimeInterval = 1800
    /// TON and Iroha payments expire within minutes.
    var shortDeadline: TimeInterval = 90
    /// Between two reads of an answer that one of a node's servers may still lack.
    var rereadDelay: TimeInterval = 2
    var firstDelay: TimeInterval = 1
    var maximumDelay: TimeInterval = 15
    var tonPauses = TonGateway.pauses
}

enum FinalityRead {
    case waiting
    case confirmed(TokenAmount?)
}

extension NetworkServices {
    func pollFinality(until deadline: Date, read: @escaping () async throws -> FinalityRead) async throws -> TokenAmount? {
        let remaining = max(0, deadline.timeIntervalSinceNow)
        let schedule = tracking
        return try await withThrowingTaskGroup(of: TokenAmount?.self) { group in
            group.addTask {
                try await Task.sleep(for: .seconds(remaining))
                throw WalletError.network("Final outcome is unknown. Check the explorer before sending again.")
            }
            group.addTask {
                var delay = schedule.firstDelay
                while true {
                    try Task.checkCancellation()
                    do {
                        if case let .confirmed(fee) = try await read() {
                            return fee
                        }
                    } catch let error as WalletError {
                        if case .transferRejected = error {
                            throw error
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch { /* A later read may recover before the deadline. */ }
                    try await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, schedule.maximumDelay)
                }
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    func receipt(_ item: ActivityItem, chain: Catalog.Network, included: (String) -> Void) async throws -> FinalityRead {
        let found = try await evmReceipt(item, chain: chain)
        if let block = found.block { included(block) }
        guard found.isFinal else { return .waiting }
        guard found.receipt == .succeeded else { throw WalletError.transferRejected("Transaction reverted.") }
        return .confirmed(found.fee)
    }

    func broadcast(
        _ bytes: Data,
        item: ActivityItem,
        chain: Catalog.Network,
        updates: AsyncThrowingStream<TransferProgress, Error>.Continuation,
        solanaValidity: SolanaBlockhashValidity? = nil,
        beforeWrite: (@Sendable () async throws -> Void)? = nil,
        accepted: () async -> Void
    ) async throws -> TokenAmount? {
        guard let hash = item.hash else { throw WalletError.storage("Missing transaction hash.") }
        if let network = chain.ton {
            let node = tonNode(network)
            let sender = try await store.tonAccount(for: item.walletID).rawAddress
            try await beforeWrite?()
            _ = try await node.fetch("blockchain/message", boc: bytes.base64EncodedString())
            await accepted()
            updates.yield(.broadcast(hash: hash, explorerURL: item.explorerURL))
            return try await pollFinality(until: Date().addingTimeInterval(tracking.shortDeadline)) {
                try await node.finality(item, sender: sender)
            }
        }
        if let network = chain.iroha {
            let ledger = IrohaLedger(deployment: network, session: session)
            try await beforeWrite?()
            try await ledger.submit(bytes, hash: hash)
            await accepted()
            updates.yield(.broadcast(hash: hash, explorerURL: nil))
            return try await pollFinality(until: Date().addingTimeInterval(tracking.shortDeadline)) {
                try await ledger.finality(hash)
            }
        }
        if chain.ecosystem == .solana {
            try await submitSolana(bytes, hash: hash, on: chain.id, beforeWrite: beforeWrite)
            await accepted()
            updates.yield(.broadcast(hash: hash, explorerURL: item.explorerURL))
            return try await pollFinality(until: Date().addingTimeInterval(tracking.evmDeadline)) {
                try await self.solanaFinality(hash, on: chain.id, validity: solanaValidity)
            }
        }
        let hex = bytes.toHex(includePrefix: true)
        if chain.evmID != nil {
            do {
                guard let remote = try await rpc(chain.id, "eth_sendRawTransaction", [hex], write: true, beforeWrite: beforeWrite) as? String,
                      remote.lowercased() == hash else {
                    throw WalletError.network("Unexpected transaction hash. Check the explorer before retrying.")
                }
            } catch let fault as RPCFault {
                switch SubmissionRefusal.evm(fault.message, hash: hash) {
                case .accepted: break
                case .refused: throw WalletError.transferRejected(fault.message)
                case .unknown: throw WalletError.network(fault.message)
                }
            }
            await accepted()
            updates.yield(.broadcast(hash: hash, explorerURL: item.explorerURL))
            var previous: String?
            return try await pollFinality(until: Date().addingTimeInterval(tracking.evmDeadline)) {
                try await self.receipt(item, chain: chain) { block in
                    if previous != block {
                        previous = block; updates.yield(.included(blockHash: block))
                    }
                }
            }
        }
        let subscription = try await watch(chain.id, extrinsic: hex)
        defer { Task { await subscription.cancel() } }
        await accepted()
        updates.yield(.broadcast(hash: hash, explorerURL: item.explorerURL))
        let deadline = Date().addingTimeInterval(tracking.substrateDeadline)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await status in subscription.events {
                    if let value = status as? [String: Any] {
                        if let block = value["inBlock"] as? String {
                            updates.yield(.included(blockHash: block))
                        }
                        if let block = value["finalized"] as? String {
                            _ = try await self.pollFinality(until: deadline) {
                                try await self.confirmDispatch(chain.id, block: block, hash: hash)
                                return .confirmed(nil)
                            }
                            return
                        }
                        if value["usurped"] != nil || value["finalityTimeout"] != nil {
                            throw WalletError.network("The transaction left the watch queue. Check the explorer.")
                        }
                    } else if let status = status as? String {
                        // The node had accepted and may have forwarded it, so another node can still include it.
                        if status == "invalid" || status == "dropped" {
                            throw WalletError.network("The node removed the transaction from its pool. Check the explorer.")
                        }
                    }
                }
                throw WalletError.network("Transaction subscription ended. Check the explorer.")
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                throw WalletError.network("Still awaiting finality. Check the explorer.")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
        return nil
    }

    func finalizedBody(_ id: ChainID, block: String) async throws -> (String, [String]) {
        guard let result = try await rpc(id, "chain_getBlock", [block]) as? [String: Any],
              let body = result["block"] as? [String: Any], let header = body["header"] as? [String: Any],
              let parent = header["parentHash"] as? String, let calls = body["extrinsics"] as? [String] else {
            throw WalletError.network("Could not read the finalized block.")
        }
        return (parent, calls)
    }

    func dispatch(_ id: ChainID, block: String, parent: String, index: Int) async throws {
        let rt = try await runtime(id, block: parent)
        let events = try await value(rt, id, block: block, module: "System", name: "Events", keys: [])
        try rt.confirmDispatch(events: events, index: index)
    }

    func confirmDispatch(_ id: ChainID, block: String, hash: String) async throws {
        let (parent, calls) = try await finalizedBody(id, block: block)
        guard let index = try Self.extrinsicIndex(hash, in: calls) else {
            throw WalletError.network("Could not confirm inclusion in the finalized block.")
        }
        try await dispatch(id, block: block, parent: parent, index: index)
    }

    static func extrinsicIndex(_ hash: String, in calls: [String]) throws -> Int? {
        try calls.firstIndex { try Data(hexStringSSF: $0).blake2b32().toHex(includePrefix: true) == hash.lowercased() }
    }
}

extension SubstrateRuntime {
    func confirmDispatch(events: JSON?, index: Int) throws {
        for record in events?.arrayValue ?? [] {
            let phase = record["phase"] ?? record[0]
            let event = record["event"] ?? record[1]
            guard phase?[0]?.stringValue == "ApplyExtrinsic", phase?[1]?.stringValue == String(index) else {
                continue
            }
            let name: String?, dispatchError: JSON?
            if event?[0]?.stringValue == "System" {
                name = event?[1]?[0]?.stringValue
                dispatchError = event?[1]?[1]?["dispatch_error"]
            } else if let pallet = event?[0]?.unsignedIntValue, let variant = event?[1]?.unsignedIntValue,
                      let module = metadata.modules.first(where: { $0.name == "System" && UInt64($0.index) == pallet }),
                      let code = UInt8(exactly: variant) {
                name = try metadata.getEvent(in: module, at: code)?.name
                dispatchError = event?[2]?[0]
            } else {
                continue
            }
            switch name {
            case "ExtrinsicSuccess":
                return
            case "ExtrinsicFailed":
                let reason = [dispatchError?[0]?.stringValue, dispatchError?[1]?[0]?.stringValue]
                    .compactMap { $0 }.joined(separator: ".")
                throw WalletError.transferRejected(reason.isEmpty ? "The runtime reported ExtrinsicFailed." : reason)
            default:
                continue
            }
        }
        throw WalletError.network("Finalized on chain. Dispatch outcome could not be verified.")
    }
}
