import Foundation
import WalletCore

struct BitcoinDiscovery: Equatable, Sendable {
    let native: BitcoinKeyDerivation.AccountDescriptor
    let wrapped: BitcoinKeyDerivation.AccountDescriptor?
}

struct BitcoinScan: Sendable {
    struct Address: Sendable {
        let address: String
        let path: String
        let index: UInt32
        let stats: BitcoinEsploraAddress

        var used: Bool { stats.chainStats.txCount > 0 || stats.mempoolStats.txCount > 0 }
        var funded: Bool { stats.totalSats > 0 }
    }

    let receive: [Address]
    let change: [Address]
    var recovered: [Address] = []
    var all: [Address] { receive + change + recovered }
    var used: [Address] { all.filter(\.used) }
    var nextReceive: Address { receive[(receive.lastIndex(where: \.used) ?? -1) + 1] }
    var nextChange: Address { change[(change.lastIndex(where: \.used) ?? -1) + 1] }
}

actor BitcoinNetworkService {
    static let assetID = AssetID.native(Catalog.bitcoinID)
    static let decimals = 8
    let indexer: BitcoinIndexer

    private enum ScanEntry {
        case active(UUID, Task<BitcoinScan, Error>)
        case ready(BitcoinScan, ContinuousClock.Instant)
    }

    private var scans: [BitcoinKeyDerivation.AccountDescriptor: ScanEntry] = [:]
    private var lastBroadcasts: [String: ContinuousClock.Instant] = [:]
    private var blockTimes: [String: Task<Int64, Error>] = [:]

    init(session: URLSession) {
        indexer = BitcoinIndexer(session: session)
    }

    static func amount(_ sats: Int64) throws -> TokenAmount {
        guard sats >= 0, sats <= BitcoinUtxoSelector.maxSatoshi,
              let amount = TokenAmount(units: String(sats), decimals: decimals) else {
            throw WalletError.network("The Bitcoin indexer reported an invalid amount.")
        }
        return amount
    }

    func scan(_ discovery: BitcoinDiscovery) async throws -> BitcoinScan {
        // Start recovery before waiting on the ordinary scan. Revoking it can then
        // cancel the outstanding task even when native address discovery is slow.
        guard let wrapped = discovery.wrapped else { return try await scan(discovery.native) }
        try Task.checkCancellation()
        let recovery = try await scan(wrapped)
        var result = try await scan(discovery.native)
        result.recovered = recovery.all
        return result
    }

    func scan(_ descriptor: BitcoinKeyDerivation.AccountDescriptor) async throws -> BitcoinScan {
        switch scans[descriptor] {
        case let .ready(result, expires) where expires > .now: return result
        case let .active(_, task): return try await task.value
        default: break
        }

        let id = UUID()
        let indexer = self.indexer
        let task = Task {
            async let receive = Self.scanBranch(descriptor, change: 0, indexer: indexer)
            async let change = Self.scanBranch(descriptor, change: 1, indexer: indexer)
            return try await BitcoinScan(receive: receive, change: change)
        }
        scans[descriptor] = .active(id, task)
        do {
            let result = try await task.value
            if case let .active(current, _)? = scans[descriptor], current == id {
                scans[descriptor] = .ready(result, .now.advanced(by: .seconds(30)))
            }
            return result
        } catch {
            if case let .active(current, _)? = scans[descriptor], current == id { scans[descriptor] = nil }
            throw error
        }
    }

    func beginBroadcast(_ hash: String) -> Bool {
        let now = ContinuousClock.now
        lastBroadcasts = lastBroadcasts.filter { $0.value > now }
        guard lastBroadcasts[hash] == nil else { return false }
        lastBroadcasts[hash] = now.advanced(by: .seconds(60))
        return true
    }

    func medianBlockTime(_ hash: String, height: Int64) async throws -> Int64 {
        if let time = blockTimes[hash] { return try await time.value }
        if blockTimes.count >= 2_048 { blockTimes.removeAll() }
        let indexer = self.indexer
        let time = Task { try await indexer.medianBlockTime(hash, height: height) }
        blockTimes[hash] = time
        do { return try await time.value }
        catch {
            blockTimes[hash] = nil
            throw error
        }
    }

    func invalidate(_ discovery: BitcoinDiscovery) {
        invalidate(discovery.native)
        if let wrapped = discovery.wrapped { invalidate(wrapped) }
    }

    func invalidate(_ descriptor: BitcoinKeyDerivation.AccountDescriptor) {
        if case let .active(_, task)? = scans[descriptor] { task.cancel() }
        scans[descriptor] = nil
    }

    private static func scanBranch(
        _ descriptor: BitcoinKeyDerivation.AccountDescriptor,
        change: UInt32,
        indexer: BitcoinIndexer
    ) async throws -> [BitcoinScan.Address] {
        let gapLimit = 20
        var gap = 0
        var addresses: [BitcoinScan.Address] = []
        // Read in small batches and consume the replies in derivation order.
        for batch in stride(from: 0, to: 1_000, by: 5) {
            try Task.checkCancellation()
            let found = try await withThrowingTaskGroup(of: BitcoinScan.Address.self) { group in
                for index in batch ..< batch + 5 {
                    group.addTask {
                        let child = UInt32(index)
                        let address = try descriptor.address(change: change, index: child)
                        let path = try BitcoinKeyDerivation.getReceivePath(
                            network: descriptor.network, index: child, change: change, purpose: descriptor.purpose
                        )
                        try Task.checkCancellation()
                        let stats = try await indexer.address(address)
                        try Self.validate(stats, expected: address)
                        return BitcoinScan.Address(address: address, path: path, index: child, stats: stats)
                    }
                }
                var results: [BitcoinScan.Address] = []
                for try await entry in group { results.append(entry) }
                return results.sorted { $0.index < $1.index }
            }
            for entry in found {
                addresses.append(entry)
                gap = entry.used ? 0 : gap + 1
                if gap == gapLimit { return addresses }
            }
        }
        throw WalletError.network("Bitcoin address discovery reached its limit before finding an unused address.")
    }

    private static func validate(_ stats: BitcoinEsploraAddress, expected: String) throws {
        let chain = stats.chainStats
        let mempool = stats.mempoolStats
        guard stats.address == expected, chain.txCount >= 0, mempool.txCount >= 0,
              chain.fundedTxoSum >= 0, chain.spentTxoSum >= 0,
              mempool.fundedTxoSum >= 0, mempool.spentTxoSum >= 0,
              chain.fundedTxoSum >= chain.spentTxoSum else {
            throw WalletError.network("Bitcoin indexer reported inconsistent address balances.")
        }
        let total = stats.confirmedSats.addingReportingOverflow(stats.mempoolSats)
        guard !total.overflow, total.partialValue >= 0, total.partialValue <= BitcoinUtxoSelector.maxSatoshi else {
            throw WalletError.network("Bitcoin indexer reported an invalid address balance.")
        }
    }

    func unspent(in scan: BitcoinScan, excluding reservations: Set<BitcoinOutpoint>) async throws -> [BitcoinSpendableUtxo] {
        var unspent: [BitcoinSpendableUtxo] = []
        var seen = Set<BitcoinOutpoint>()
        var height: Int64?
        var mature: [String: Bool] = [:]
        for entry in scan.all.filter(\.funded) {
            let coins = try await indexer.unspent(entry.address)
            for coin in coins where coin.status.confirmed {
                guard coin.value > 0, coin.value <= BitcoinUtxoSelector.maxSatoshi,
                      coin.vout >= 0, coin.vout <= Int64(UInt32.max),
                      let txid = try? BitcoinIndexerRoutes.normalizeTxid(coin.txid),
                      let block = coin.status.blockHeight, block >= 0, block <= Int64(UInt32.max) else {
                    throw WalletError.network("Bitcoin indexer reported an invalid unspent output.")
                }
                let outpoint = BitcoinOutpoint(txid: txid, vout: coin.vout)
                guard seen.insert(outpoint).inserted else {
                    throw WalletError.network("Bitcoin indexer reported a duplicate unspent output.")
                }
                if reservations.contains(outpoint) { continue }

                if height == nil { height = try await indexer.tipHeight() }
                guard let height, block <= height else {
                    throw WalletError.network("Bitcoin indexer reported an output ahead of the chain tip.")
                }
                // At tip + 1 a coinbase payment must be at least 100 blocks old.
                if height - block < 99 {
                    if mature[txid] == nil {
                        guard let source = try await indexer.transaction(txid),
                              source.status.confirmed, let coinbase = source.vin.first?.isCoinbase else {
                            throw WalletError.network("Bitcoin indexer could not verify the funding transaction.")
                        }
                        mature[txid] = !coinbase
                    }
                    if mature[txid] == false { continue }
                }
                unspent.append(.init(
                    address: entry.address, derivationPath: entry.path, txid: txid, valueSats: coin.value, vout: coin.vout
                ))
            }
        }
        return unspent
    }

    func balance(_ descriptor: BitcoinDiscovery, excluding reservations: Set<BitcoinOutpoint>) async throws -> AssetBalance {
        let scan = try await scan(descriptor)
        let total = try Self.sum(scan.all.map { $0.stats.totalSats })
        let coins = try await unspent(in: scan, excluding: reservations)
        let confirmed = try Self.sum(coins.map(\.valueSats))
        // A payment may arrive at the indexer between the scan and the UTXO query.
        let transferable = min(confirmed, total)
        return try AssetBalance(
            assetID: Self.assetID,
            total: Self.amount(total),
            transferable: Self.amount(transferable),
            locked: Self.amount(total - transferable)
        )
    }

    static func sum(_ sats: [Int64]) throws -> Int64 {
        try sats.reduce(0) { total, value in
            let (sum, overflow) = total.addingReportingOverflow(value)
            guard value >= 0, !overflow, sum <= BitcoinUtxoSelector.maxSatoshi else {
                throw WalletError.network("Bitcoin indexer reported an invalid total.")
            }
            return sum
        }
    }
}

extension EngineStore {
    func receiveAddress(of id: WalletID, on chainID: ChainID) async throws -> String {
        guard !AssetID.native(chainID).isPortfolioOnly else { throw WalletError.unsupportedChain }
        guard chainID == Catalog.bitcoinID else { return try address(of: id, on: chainID) }
        let descriptor = try bitcoinDescriptor(of: id)
        let scan = try await bitcoin.scan(descriptor)
        try Task.checkCancellation()
        guard try bitcoinDescriptor(of: id) == descriptor else { throw WalletError.walletNotFound }
        return scan.nextReceive.address
    }

    func reservedBitcoinInputs() throws -> Set<BitcoinOutpoint> {
        try Set(localTransfers().lazy.filter(\.reservesCoins).flatMap { $0.bitcoinInputs ?? [] })
    }

    /// The coins that the next payment may not choose. Those of a payment that still
    /// stops the account stay on offer. `submit` settles that one before it signs, and
    /// a wallet with a single coin could never confirm, and be told about it, otherwise.
    func unavailableBitcoinInputs() throws -> Set<BitcoinOutpoint> {
        try Set(localTransfers().lazy.filter { $0.reservesCoins && !HoldRule.holds($0.item.status, told: $0.told) }
            .flatMap { $0.bitcoinInputs ?? [] })
    }
}
