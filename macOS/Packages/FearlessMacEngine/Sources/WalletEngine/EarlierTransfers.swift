import BigInt
import Foundation
import SSFUtils
import WalletCore

extension LocalTransfer {
    var sender: String? { slot?.sender ?? solanaValidity?.sender }

    /// Whether its coins are kept for it, and the same signed bytes offered to the network again.
    var reservesCoins: Bool { HoldRule.reserves(item.status, told: told) }
}

extension HeldTransfer {
    /// This payment, and the earlier ones whose place it took. One of those can still land
    /// instead of it, so what holds for this one holds for them: nobody can tell which one
    /// went through, and the next payment has to exclude each of them.
    var undecided: [LocalTransfer] { rivals.filter { $0.item.status == .pending && $0.told == .replaceable } + [record] }

    func stop(_ state: EarlierTransferNotice.State) -> [(item: ActivityItem, state: EarlierTransferNotice.State)] {
        undecided.map { ($0.item, state) }
    }
}

extension EngineStore {
    /// An account on a network as records and transfer slots spell it.
    func transferAccount(of wallet: Wallet, on chainID: ChainID) -> String? {
        if (try? Catalog.chain(chainID).ton) != nil { return try? tonAccount(for: wallet.id).rawAddress }
        return try? address(of: wallet.id, on: chainID)
    }

    /// The payments that stop the account's next one, oldest first. A record
    /// that a later payment at the same nonce, sequence number or coin already
    /// replaced does not: that later one holds instead. Neither does the older
    /// record of a transaction that has two.
    func heldTransfers(on chainID: ChainID, sender: String) throws -> [HeldTransfer] {
        let records = try localTransfers().filter { $0.item.assetID.chainID == chainID }
        guard records.contains(where: { HoldRule.holds($0.item.status, told: $0.told) }) else { return [] }
        let signers = try Dictionary(wallets().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return records.indices.compactMap { index in
            let record = records[index]
            guard HoldRule.holds(record.item.status, told: record.told) else { return nil }
            let account = record.sender ?? signers[record.item.walletID].flatMap { transferAccount(of: $0, on: chainID) }
            // A record that no longer names its account may be this one's.
            guard account.map({ HoldRule.sameAccount($0, sender) }) ?? true else { return nil }
            let others = records.indices.filter { $0 != index && records[$0].item.status != .failed }
            guard !others.contains(where: {
                $0 > index && (records[$0].excludes(record) || records[$0].item.hash == record.item.hash)
            }) else { return nil }
            return HeldTransfer(record: record, sender: account, rivals: others.map { records[$0] }.filter { $0.excludes(record) })
        }
    }

    /// Earlier payments whose place the next one takes, as the user was told, latest first.
    func replaceableTransfers(on chainID: ChainID, sender: String) throws -> [LocalTransfer] {
        try heldTransfers(on: chainID, sender: sender)
            .filter { $0.record.told == .replaceable && $0.record.item.status == .pending }.flatMap { $0.undecided.reversed() }
    }

    /// Writes the account into unsettled records of 1.0.1 and 1.0.2 while the
    /// wallet that signed them is still on this Mac.
    func nameSenders() throws {
        var records = try localTransfers()
        let open = records.indices.filter {
            records[$0].sender == nil && HoldRule.holds(records[$0].item.status, told: records[$0].told)
        }
        guard !open.isEmpty else { return }
        let signers = try Dictionary(wallets().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for index in open {
            let item = records[index].item
            guard let account = signers[item.walletID].flatMap({ transferAccount(of: $0, on: item.assetID.chainID) }) else { continue }
            records[index].slot = SignedSlot(sender: account)
            changed = true
        }
        if changed { try files.write(records, "activity.json") }
    }

    /// Writes the slot that the network named for a payment of 1.0.1 or 1.0.2.
    func name(_ item: ActivityItem, _ slot: SignedSlot) throws {
        var records = try localTransfers()
        guard let index = records.firstIndex(where: { $0.item.id == item.id }) else { return }
        records[index].slot = slot
        try files.write(records, "activity.json")
    }

    /// Marks what the user has read. Only a message this app really gave
    /// counts: a hash the network accepted, or the notice that stopped a payment.
    func acknowledge(_ receipts: [TransferReceipt]) throws {
        guard key != nil else { return }
        // Two wallets of one account can both have recorded one transaction, so a notice counts for each row.
        var records = try localTransfers(), read = Set<String>(), changed = false
        for receipt in receipts {
            for index in records.indices where records[index].item.assetID.chainID == receipt.chainID
                && records[index].item.hash == receipt.hash {
                let id = records[index].item.id
                switch receipt.message {
                case .sent:
                    guard acceptedTransfers.contains(id), (records[index].told ?? .nothing) == .nothing else { continue }
                case .reachedNetwork, .unverified, .replaceable:
                    guard noticedTransfers[id] == receipt.message else { continue }
                    read.insert(id)
                }
                records[index].told = .init(receipt.message)
                changed = true
            }
        }
        if changed { try files.write(records, "activity.json") }
        read.forEach(noticeRead)
    }

    /// A payment that the network has forgotten stops the account again, so that
    /// the next one can take its place and its coins do not stay reserved for good.
    func holdAgain(_ item: ActivityItem) throws {
        var records = try localTransfers()
        for index in records.indices where records[index].item.id == item.id && records[index].item.status == .pending {
            records[index].told = .nothing
        }
        try files.write(records, "activity.json")
    }
}

/// The one-time slots the next payment must use, so that it and an earlier
/// payment that is not proven dead can never both land.
struct SharedSlots {
    var evmNonce: UInt64?
    /// The next payment spends at least one coin of each, and of each that these took the place of.
    var coins: [HeldTransfer] = []

    /// False when the earlier payments need two different slots.
    mutating func add(_ transfer: HeldTransfer) -> Bool {
        let record = transfer.record
        if record.bitcoinInputs?.isEmpty == false { coins.append(transfer); return true }
        if let nonce = record.slot?.evmNonce, evmNonce == nil || evmNonce == nonce { evmNonce = nonce; return true }
        return false
    }
}

/// What the network says about one earlier payment.
struct Finding {
    let verdict: HoldRule.Verdict
    /// Final on the network, so Activity may show the outcome.
    var isFinal = false
    var fee: TokenAmount?

    init(_ verdict: HoldRule.Verdict, isFinal: Bool = false, fee: TokenAmount? = nil) {
        self.verdict = verdict
        self.isFinal = isFinal
        self.fee = fee
    }
}

extension NetworkServices {
    /// The account a payment is sent from, as records and transfer slots spell it.
    func transferAccount(_ walletID: WalletID, on id: ChainID) async throws -> String {
        if try Catalog.chain(id).ton != nil { return try await store.tonAccount(for: walletID).rawAddress }
        return try await store.address(of: walletID, on: id)
    }

    /// What a submission holds from before it reads the nonce until the node
    /// accepts it: the sender account on the network, since the node counts
    /// nonces per account and several wallets can hold one account (the
    /// Substrate paths and password rules of one phrase share its EVM account).
    static func transferSlot(on id: ChainID, sender: String) throws -> String {
        guard let network = try Catalog.chain(id).ton else { return id.rawValue + "/" + sender }
        return TonTransferTransactionRequest.submissionKey(network: network == .testnet ? .testnet : .mainnet, sender: sender)
    }

    /// Runs one signing under the account's slot, after its earlier payments are settled.
    /// For signatures that leave the app without being submitted here.
    func withSettledAccount<Value: Sendable>(on id: ChainID, sender: String, _ sign: () async throws -> Value) async throws -> Value {
        let slot = try Self.transferSlot(on: id, sender: sender)
        let owner = try await store.beginTransfer(slot)
        do {
            _ = try await settleEarlier(on: id, sender: sender)
            let value = try await sign()
            await store.endTransfer(slot, owner: owner)
            return value
        } catch {
            await store.endTransfer(slot, owner: owner)
            throw error
        }
    }

    func acknowledge(_ receipts: [TransferReceipt]) async {
        try? await store.acknowledge(receipts)
    }

    /// Settles the account's earlier payments from the network. Runs inside the
    /// account's transfer slot, before anything is signed, on every path that
    /// signs for an account. Throws `.earlierTransfer` while one is unresolved,
    /// or once for each whose outcome the user has not read.
    func settleEarlier(on id: ChainID, sender: String) async throws -> SharedSlots {
        while true {
            try Task.checkCancellation()
            let held = try await store.heldTransfers(on: id, sender: sender)
            var slots = SharedSlots(), states: [(item: ActivityItem, state: EarlierTransferNotice.State)] = [], released = false
            for transfer in held {
                let record = transfer.record, item = record.item
                guard item.hash != nil else { continue }
                let finding: Finding
                do { finding = try await settle(transfer) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    let age = await store.now.timeIntervalSince(item.timestamp)
                    if HoldRule.unreadable(age: age) == .unverified { states += transfer.stop(.told(.unverified)) }
                    else { states.append((item, .notChecked)) }
                    continue
                }
                switch finding.verdict {
                case .nothingMoved:
                    try await store.update(item, status: .failed)
                    released = true
                case .reachedNetwork:
                    if finding.isFinal { try await store.update(item, status: .success, actualFee: finding.fee) }
                    states.append((item, .told(.reachedNetwork)))
                case .unverified: states += transfer.stop(.told(.unverified))
                case .replaceable where record.told != .replaceable: states.append((item, .told(.replaceable)))
                case .replaceable:
                    if !slots.add(transfer) { states.append((item, .mayStillLand)) }
                case .mayStillLand: states.append((item, .mayStillLand))
                }
            }
            // The payment it had replaced holds again.
            if released { continue }
            try await stop(states, on: id)
            return slots
        }
    }

    /// Stops the payment that would be signed next if there is anything to
    /// say. One that may still land is a refusal, and the rest waits for it.
    func stop(_ states: [(item: ActivityItem, state: EarlierTransferNotice.State)], on id: ChainID) async throws {
        guard !states.isEmpty else { return }
        var notices: [String: TransferReceipt.Message] = [:]
        for case let (item, .told(message)) in states { notices[item.id] = message }
        let refused = notices.count < states.count
        let shown = refused ? states.filter { notices[$0.item.id] == nil } : states
        if !refused { await store.notice(notices) }
        throw WalletError.earlierTransfer(.init(chainID: id, entries: shown.compactMap { entry in
            entry.item.hash.map { .init(hash: $0, state: entry.state) }
        }))
    }

    /// Asks the network about one payment that stops the account. Throws when a lookup fails.
    private func settle(_ transfer: HeldTransfer) async throws -> Finding {
        let record = transfer.record, item = record.item
        let chain = try Catalog.chain(item.assetID.chainID)
        if item.status == .success { return Finding(.reachedNetwork, isFinal: true) }
        // The journal already knows the payment that used the slot.
        if transfer.rivals.contains(where: { $0.item.status == .success }) { return Finding(.nothingMoved) }
        let now = await store.now, age = now.timeIntervalSince(item.timestamp)
        if chain.ecosystem == .bitcoin { return try await settleBitcoin(record, age: age) }
        if let network = chain.ton {
            return try await settleTon(transfer, network: network, now: now.timeIntervalSince1970)
        }
        if let deployment = chain.iroha { return try await settleIroha(record, on: deployment, now: now.timeIntervalSince1970, age: age) }
        if chain.ecosystem == .solana { return try await settleSolana(record, on: chain.id, age: age) }
        if chain.evmID != nil { return try await settleEVM(transfer, chain: chain, age: age) }
        guard let mortality = record.mortality else {
            // Only an indexer can find a payment without a recorded era.
            let old = HoldRule.aged(age, HoldRule.Wait.lookup)
            do { if let finding = try await indexed(record, chain: chain, sender: transfer.sender) { return finding } }
            catch { if !old { throw error } }
            return Finding(old ? .unverified : .mayStillLand)
        }
        return try await settleSubstrate(item, chain: chain, mortality: mortality, sender: transfer.sender)
    }

    // MARK: EVM

    private func settleEVM(_ transfer: HeldTransfer, chain: Catalog.Network, age: TimeInterval) async throws -> Finding {
        let record = transfer.record, item = record.item
        var nonce = record.slot?.evmNonce, sender = transfer.sender
        if nonce == nil, let hash = item.hash,
           let tx = try await rpc(chain.id, "eth_getTransactionByHash", [hash]) as? [String: Any],
           (tx["hash"] as? String)?.lowercased() == hash.lowercased(), let value = tx["nonce"], let from = tx["from"] as? String {
            // A node still knows the payment of an older version, with its nonce.
            nonce = try UInt64(exactly: Self.quantity(value))
            sender = sender ?? from
            if let sender { try await store.name(item, SignedSlot(sender: sender, evmNonce: nonce)) }
        }
        // The count comes first: a payment that lands between the two reads then has a receipt.
        var latest: UInt64?
        if nonce != nil, let sender {
            latest = try await UInt64(exactly: Self.quantity(rpc(chain.id, "eth_getTransactionCount", [sender, "latest"])))
        }
        var found = try await evmReceipt(item, chain: chain), rival = HoldRule.EVMRival.none
        if found.receipt == .none, let nonce, let latest, latest > nonce {
            // One server can know the new count before the next one has the receipt.
            for read in 0 ..< Self.receiptReads {
                if read > 0 {
                    try await Task.sleep(for: .seconds(tracking.rereadDelay))
                    found = try await evmReceipt(item, chain: chain)
                }
                guard found.receipt == .none else { break }
                for other in transfer.rivals {
                    let landed = try await evmReceipt(other.item, chain: chain)
                    if landed.receipt != .none { rival = .landed(finalized: landed.isFinal) }
                }
                if rival != .none { break }
            }
        }
        var pooled: UInt64?
        if found.receipt == .none, rival == .none, let nonce, latest == nonce, let sender {
            pooled = try await UInt64(exactly: Self.quantity(rpc(chain.id, "eth_getTransactionCount", [sender, "pending"])))
        }
        let verdict = HoldRule.evm(nonce: nonce, latest: latest, pooled: pooled, receipt: found.receipt, rival: rival, age: age)
        return Finding(verdict, isFinal: found.isFinal || rival != .none, fee: found.fee)
    }

    /// How often a missing receipt is asked for once its nonce is used.
    private static let receiptReads = 4

    func evmReceipt(_ item: ActivityItem, chain: Catalog.Network) async throws
        -> (receipt: HoldRule.EVMReceipt, isFinal: Bool, fee: TokenAmount?, block: String?) {
        guard let hash = item.hash else { throw WalletError.storage("Missing transaction hash.") }
        let reply = try await rpc(chain.id, "eth_getTransactionReceipt", [hash])
        if reply is NSNull { return (.none, false, nil, nil) }
        guard let receipt = reply as? [String: Any], (receipt["transactionHash"] as? String)?.lowercased() == hash.lowercased(),
              let block = receipt["blockHash"] as? String, let height = receipt["blockNumber"] as? String else {
            throw WalletError.network("Invalid transaction receipt.")
        }
        switch receipt["status"] as? String {
        case "0x0":
            let isFinal = try await evmFinalized(block, height: height, chain: chain.id)
            return (.reverted(finalized: isFinal), isFinal, nil, block)
        case "0x1":
            let isFinal = (try? await evmFinalized(block, height: height, chain: chain.id)) ?? false
            var fee: TokenAmount?
            if let used = receipt["gasUsed"], let price = receipt["effectiveGasPrice"], let decimals = chain.assets.first?.decimals {
                fee = try? Self.amount(Self.quantity(used) * Self.quantity(price), decimals: decimals)
            }
            return (.succeeded, isFinal, fee, block)
        default: throw WalletError.network("Invalid transaction receipt.")
        }
    }

    /// Whether the block is final and on the chain. A node without the
    /// `finalized` tag answers with depth instead, so that a hold still ends.
    private func evmFinalized(_ block: String, height: String, chain: ChainID) async throws -> Bool {
        let final: BigUInt
        do {
            guard let finalized = try await rpc(chain, "eth_getBlockByNumber", ["finalized", false]) as? [String: Any],
                  let number = finalized["number"] else { return false }
            final = try Self.quantity(number)
        } catch is CancellationError { throw CancellationError() }
        catch {
            let latest = try await Self.quantity(rpc(chain, "eth_blockNumber"))
            guard latest > Self.finalDepth else { return false }
            final = latest - Self.finalDepth
        }
        guard try final >= Self.quantity(height),
              let canonical = try await rpc(chain, "eth_getBlockByNumber", [height, false]) as? [String: Any]
        else { return false }
        return (canonical["hash"] as? String)?.lowercased() == block.lowercased()
    }

    /// Deeper than any reorganization seen on the catalog's EVM networks.
    private static let finalDepth: BigUInt = 256

    // MARK: Substrate

    private func settleSubstrate(_ item: ActivityItem, chain: Catalog.Network, mortality: MortalTransfer,
                                 sender: String?) async throws -> Finding {
        // The nonce is read in the state of the same finalized block that gives the height.
        let head = try await blockHash(chain.id)
        let height = try await substrateHeight(chain.id, block: head)
        let nonce = try await finalizedNonce(sender, chain: chain, block: head)
        var search = HoldRule.EraSearch.unread
        let expired = height >= mortality.birth.addingReportingOverflow(MortalTransfer.period).partialValue
        if mortality.exhausted == true { search = .absent }
        else if nonce.map({ $0 > UInt64(mortality.nonce) }) ?? false
            || (expired && (nonce != UInt64(mortality.nonce) || mortality.nonce == 0)) {
            do { search = try await searchEra(item, chain: chain.id, mortality: mortality, height: height) }
            catch is CancellationError { throw CancellationError() }
            catch { /* The nonce alone still answers. */ }
        }
        return Finding(HoldRule.substrate(recorded: mortality.nonce, birth: mortality.birth, period: MortalTransfer.period,
                                          head: height, nonce: nonce, search: search), isFinal: true)
    }

    // MARK: Bitcoin

    private func settleBitcoin(_ record: LocalTransfer, age: TimeInterval) async throws -> Finding {
        guard let hash = record.item.hash else { throw WalletError.storage("Missing Bitcoin transaction hash.") }
        // Reconciliation offers the same signed bytes to the network again.
        if record.told != .replaceable { try? await reconcileBitcoin(record) }
        if let transaction = try await bitcoin.indexer.transaction(hash) {
            return try Finding(HoldRule.bitcoin(.listed, hasInputs: true, age: age), isFinal: transaction.status.confirmed,
                               fee: transaction.fee.map(BitcoinNetworkService.amount))
        }
        var answer = HoldRule.BitcoinAnswer.unlisted
        for input in record.bitcoinInputs ?? [] {
            guard let confirmed = try await rivalSpend(of: input, hash: hash) else { continue }
            answer = .rival(confirmed: confirmed)
            if confirmed { break }
        }
        return Finding(HoldRule.bitcoin(answer, hasInputs: record.bitcoinInputs?.isEmpty == false, age: age), isFinal: true)
    }

    // MARK: TON

    private func settleTon(_ transfer: HeldTransfer, network: TonNetwork, now: TimeInterval) async throws -> Finding {
        let record = transfer.record, node = TonNode(network: network, session: session)
        var sequence: UInt32?
        if let sender = transfer.sender, record.slot?.tonSequence != nil { sequence = try await node.sequence(of: sender) }
        var trace = HoldRule.TonTrace.none, rival = HoldRule.TonTrace.none, fee: TokenAmount?
        for read in 0 ..< Self.receiptReads {
            if read > 0 { try await Task.sleep(for: .seconds(tracking.rereadDelay)) }
            (trace, fee) = try await node.trace(of: record.item, sender: transfer.sender)
            guard trace == .none else { break }
            for other in transfer.rivals where rival == .none || rival == .walletFailed {
                let seen = try await node.trace(of: other.item, sender: transfer.sender).0
                if seen != .none { rival = seen }
            }
            // An indexer can follow the account's sequence number with some delay.
            guard rival == .none || rival == .walletFailed, let used = record.slot?.tonSequence, let sequence, sequence > used else { break }
        }
        let verdict = HoldRule.ton(sequence: record.slot?.tonSequence, signed: record.item.timestamp.timeIntervalSince1970,
                                   expires: record.slot?.expires ?? .max, now: now, current: sequence,
                                   trace: trace, rival: rival)
        return Finding(verdict, isFinal: true, fee: fee)
    }

    // MARK: Iroha

    private func settleIroha(_ record: LocalTransfer, on deployment: IrohaConnectNetwork, now: TimeInterval,
                             age: TimeInterval) async throws -> Finding {
        guard let hash = record.item.hash else { throw WalletError.storage("Missing transaction hash.") }
        let answer = try await IrohaLedger(deployment: deployment, session: session).answer(hash)
        let expires = record.slot?.expires
            ?? UInt64(max(0, record.item.timestamp.timeIntervalSince1970)) + NativeXorTransfer.ttl / 1000
        return Finding(HoldRule.iroha(answer, expires: expires, now: now, age: age), isFinal: true)
    }

    // MARK: Solana

    private func settleSolana(_ record: LocalTransfer, on id: ChainID, age: TimeInterval) async throws -> Finding {
        guard let signature = record.item.hash else { throw WalletError.storage("Missing Solana signature.") }
        let answers = await solanaAnswers(signature, on: id, since: record.solanaValidity?.slot)
        guard answers.contains(where: { $0.answer != .unavailable }) || HoldRule.aged(age, HoldRule.Wait.lookup) else {
            throw WalletError.network("Solana RPC endpoints are unavailable.")
        }
        let verdict = HoldRule.solana(lastValidBlockHeight: record.solanaValidity?.lastValidBlockHeight,
                                      answers: answers.map(\.answer), age: age)
        return Finding(verdict, isFinal: verdict == .nothingMoved || answers.contains { $0.answer == .succeeded && $0.finalized })
    }
}
