import Foundation

final class BitcoinReceiveDiscovery {
    static let defaultMaxLookahead = 1000
    static let maxGapLimit = 100
    static let maxLookahead = 10000

    private let client: BitcoinIndexerClientProtocol

    init(client: BitcoinIndexerClientProtocol) {
        self.client = client
    }

    func discover(
        mnemonic: String,
        passphrase: String = "",
        network: BitcoinKeyDerivation.Network = .mainnet,
        baseURL: String? = nil,
        gapLimit: Int? = nil,
        maxLookahead: Int = BitcoinReceiveDiscovery.defaultMaxLookahead
    ) async throws -> BitcoinReceiveDiscoveryResult {
        let resolvedGapLimit = gapLimit ?? Self.defaultGapLimit(for: network)
        try validateParams(mnemonic: mnemonic, gapLimit: resolvedGapLimit, maxLookahead: maxLookahead)

        return try await discoverBranch(
            mnemonic: mnemonic,
            passphrase: passphrase,
            network: network,
            baseURL: baseURL,
            gapLimit: resolvedGapLimit,
            maxLookahead: maxLookahead,
            change: 0
        )
    }

    func discoverWallet(
        mnemonic: String,
        passphrase: String = "",
        network: BitcoinKeyDerivation.Network = .mainnet,
        baseURL: String? = nil,
        gapLimit: Int? = nil,
        maxLookahead: Int = BitcoinReceiveDiscovery.defaultMaxLookahead
    ) async throws -> BitcoinReceiveDiscoveryResult {
        let resolvedGapLimit = gapLimit ?? Self.defaultGapLimit(for: network)
        try validateParams(mnemonic: mnemonic, gapLimit: resolvedGapLimit, maxLookahead: maxLookahead)

        let receive = try await discoverBranch(
            mnemonic: mnemonic,
            passphrase: passphrase,
            network: network,
            baseURL: baseURL,
            gapLimit: resolvedGapLimit,
            maxLookahead: maxLookahead,
            change: 0
        )
        let change = try await discoverBranch(
            mnemonic: mnemonic,
            passphrase: passphrase,
            network: network,
            baseURL: baseURL,
            gapLimit: resolvedGapLimit,
            maxLookahead: maxLookahead,
            change: 1
        )

        return BitcoinReceiveDiscoveryResult(
            addresses: receive.addresses + change.addresses,
            gapLimit: resolvedGapLimit,
            lastUsedIndex: receive.lastUsedIndex,
            nextReceiveAddress: receive.nextReceiveAddress,
            nextReceiveIndex: receive.nextReceiveIndex,
            usedAddresses: receive.usedAddresses + change.usedAddresses
        )
    }

    /// The same walk as `discoverWallet(mnemonic:)`, from the account's public descriptor: the
    /// addresses, paths and balances are identical, and no secret is read.
    func discoverWallet(
        descriptor: BitcoinKeyDerivation.AccountDescriptor,
        baseURL: String? = nil,
        gapLimit: Int? = nil,
        maxLookahead: Int = BitcoinReceiveDiscovery.defaultMaxLookahead
    ) async throws -> BitcoinReceiveDiscoveryResult {
        let network = descriptor.network
        let resolvedGapLimit = gapLimit ?? Self.defaultGapLimit(for: network)
        try validateLimits(gapLimit: resolvedGapLimit, maxLookahead: maxLookahead)

        var branches: [BitcoinReceiveDiscoveryResult] = []
        for account in [descriptor, descriptor.wrappedDescriptor].compactMap({ $0 }) {
            for change: UInt32 in [0, 1] {
                branches.append(try await discoverBranch(
                    network: network,
                    baseURL: baseURL,
                    gapLimit: resolvedGapLimit,
                    maxLookahead: maxLookahead,
                    change: change,
                    purpose: account.purpose
                ) { _, index in
                    try account.address(change: change, index: index)
                })
            }
        }
        let receive = branches[0]

        return BitcoinReceiveDiscoveryResult(
            addresses: branches.flatMap(\.addresses),
            gapLimit: resolvedGapLimit,
            lastUsedIndex: receive.lastUsedIndex,
            nextReceiveAddress: receive.nextReceiveAddress,
            nextReceiveIndex: receive.nextReceiveIndex,
            usedAddresses: branches.flatMap(\.usedAddresses)
        )
    }

    func balance(
        address: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String? = nil
    ) async throws -> BitcoinAddressBalanceResult {
        let stats = try await client.address(
            address: address,
            network: network.indexerNetwork,
            baseURL: baseURL
        )
        _ = try transactionCount(stats)

        guard stats.confirmedSats >= 0, stats.totalSats >= 0 else {
            throw BitcoinBalanceSyncError.invalidAddressBalance
        }

        return BitcoinAddressBalanceResult(
            confirmedSats: stats.confirmedSats,
            mempoolSats: stats.mempoolSats,
            totalSats: stats.totalSats
        )
    }

    /// The confirmed, unspent value at an address: what a transfer can spend right now. Esplora
    /// leaves out coins a mempool transaction already spends, and unconfirmed coins (incoming
    /// payments, the wallet's own pending change) are not spendable until they confirm.
    func confirmedSpendableSats(
        address: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String? = nil
    ) async throws -> Int64 {
        let utxos = try await client.utxos(address: address, network: network.indexerNetwork, baseURL: baseURL)
        var total: Int64 = 0
        for utxo in utxos where utxo.status.confirmed {
            guard utxo.value > 0 else {
                throw BitcoinBalanceSyncError.invalidAddressBalance
            }
            let sum = total.addingReportingOverflow(utxo.value)
            guard !sum.overflow else {
                throw BitcoinBalanceSyncError.balanceOverflow
            }
            total = sum.partialValue
        }
        return total
    }

    private func discoverBranch(
        mnemonic: String,
        passphrase: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String?,
        gapLimit: Int,
        maxLookahead: Int,
        change: UInt32
    ) async throws -> BitcoinReceiveDiscoveryResult {
        try await discoverBranch(
            network: network,
            baseURL: baseURL,
            gapLimit: gapLimit,
            maxLookahead: maxLookahead,
            change: change
        ) { path, _ in
            try BitcoinKeyDerivation.deriveKey(
                mnemonic: mnemonic,
                passphrase: passphrase,
                derivationPath: path,
                network: network
            ).address
        }
    }

    /// Walks one branch (0 receive, 1 change) to the gap limit. `addressAt` gives the address of
    /// a path and its index: from the phrase, or from the account's public descriptor.
    private func discoverBranch(
        network: BitcoinKeyDerivation.Network,
        baseURL: String?,
        gapLimit: Int,
        maxLookahead: Int,
        change: UInt32,
        purpose: BitcoinKeyDerivation.Purpose = .native,
        addressAt: (String, UInt32) throws -> String
    ) async throws -> BitcoinReceiveDiscoveryResult {
        let indexerNetwork = network.indexerNetwork
        var addresses: [BitcoinReceiveDiscoveredAddress] = []
        var consecutiveUnused = 0
        var index = 0
        var lastUsedIndex: Int?

        while consecutiveUnused < gapLimit, index < maxLookahead {
            try Task.checkCancellation()
            let path = try BitcoinKeyDerivation.getReceivePath(
                network: network,
                index: UInt32(index),
                change: change,
                purpose: purpose
            )
            try Task.checkCancellation()
            let address = try addressAt(path, UInt32(index))
            let stats = try await client.address(address: address, network: indexerNetwork, baseURL: baseURL)
            guard stats.address == address else { throw BitcoinBalanceSyncError.invalidAddressBalance }
            let txCount = try transactionCount(stats)
            let used = txCount > 0
            let discovered = BitcoinReceiveDiscoveredAddress(
                address: address,
                index: index,
                path: path,
                confirmedSats: stats.confirmedSats,
                mempoolSats: stats.mempoolSats,
                totalSats: stats.totalSats,
                txCount: txCount,
                used: used
            )

            addresses.append(discovered)

            if used {
                lastUsedIndex = index
                consecutiveUnused = 0
            } else {
                consecutiveUnused += 1
            }

            index += 1
        }

        guard consecutiveUnused >= gapLimit else {
            throw BitcoinReceiveDiscoveryError.lookaheadExhausted
        }

        let nextReceiveIndex = (lastUsedIndex ?? -1) + 1
        let nextReceivePath = try BitcoinKeyDerivation.getReceivePath(
            network: network,
            index: UInt32(nextReceiveIndex),
            change: change,
            purpose: purpose
        )
        let nextReceiveAddress = try addressAt(nextReceivePath, UInt32(nextReceiveIndex))

        return BitcoinReceiveDiscoveryResult(
            addresses: addresses,
            gapLimit: gapLimit,
            lastUsedIndex: lastUsedIndex,
            nextReceiveAddress: nextReceiveAddress,
            nextReceiveIndex: nextReceiveIndex,
            usedAddresses: addresses.filter(\.used)
        )
    }

    private func validateParams(mnemonic: String, gapLimit: Int, maxLookahead: Int) throws {
        guard !mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BitcoinReceiveDiscoveryError.mnemonicRequired
        }
        try validateLimits(gapLimit: gapLimit, maxLookahead: maxLookahead)
    }

    private func validateLimits(gapLimit: Int, maxLookahead: Int) throws {
        guard gapLimit > 0, gapLimit <= Self.maxGapLimit else {
            throw BitcoinReceiveDiscoveryError.invalidGapLimit
        }
        guard maxLookahead >= gapLimit, maxLookahead <= Self.maxLookahead else {
            throw BitcoinReceiveDiscoveryError.invalidMaxLookahead
        }
    }

    private func transactionCount(_ address: BitcoinEsploraAddress) throws -> Int {
        guard address.chainStats.txCount >= 0, address.mempoolStats.txCount >= 0 else {
            throw BitcoinReceiveDiscoveryError.invalidTransactionCount
        }

        let total = address.chainStats.txCount.addingReportingOverflow(address.mempoolStats.txCount)
        guard !total.overflow, total.partialValue >= 0 else {
            throw BitcoinReceiveDiscoveryError.invalidTransactionCount
        }

        return total.partialValue
    }

    private static func defaultGapLimit(for network: BitcoinKeyDerivation.Network) -> Int {
        switch network {
        case .mainnet:
            return UniversalWalletRegistry.bitcoinMainnet.defaultGapLimit
        case .testnet:
            return UniversalWalletRegistry.bitcoinTestnet.defaultGapLimit
        }
    }
}

struct BitcoinReceiveDiscoveredAddress: Equatable {
    let address: String
    let index: Int
    let path: String
    let confirmedSats: Int64
    let mempoolSats: Int64
    let totalSats: Int64
    let txCount: Int
    let used: Bool
}

struct BitcoinReceiveDiscoveryResult: Equatable {
    let addresses: [BitcoinReceiveDiscoveredAddress]
    let gapLimit: Int
    let lastUsedIndex: Int?
    let nextReceiveAddress: String
    let nextReceiveIndex: Int
    let usedAddresses: [BitcoinReceiveDiscoveredAddress]
}

enum BitcoinReceiveDiscoveryError: Error, Equatable {
    case mnemonicRequired
    case invalidGapLimit
    case invalidMaxLookahead
    case invalidTransactionCount
    case lookaheadExhausted
}

private extension BitcoinKeyDerivation.Network {
    var indexerNetwork: BitcoinIndexerNetwork {
        switch self {
        case .mainnet:
            return .mainnet
        case .testnet:
            return .testnet
        }
    }
}
