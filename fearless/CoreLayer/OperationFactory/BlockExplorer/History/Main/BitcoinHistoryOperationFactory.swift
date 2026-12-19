import BigInt
import CryptoKit
import Foundation
import RobinHood
import SSFModels
import SSFUtils

final class BitcoinHistoryOperationFactory {
    static let paginationLastSeenTxidKey = "lastSeenTxid"

    private static let supportedChainIds: Set<String> = [
        UniversalWalletRegistry.bitcoinMainnet.chainId,
        UniversalWalletRegistry.bitcoinMainnet.id,
        UniversalWalletRegistry.bitcoinTestnet.chainId,
        UniversalWalletRegistry.bitcoinTestnet.id
    ]

    /// Bind reads and cached rows to the wallet the user opened, including recovery opt-in.
    struct WalletScope {
        let wallet: MetaAccountModel
        let chainId: String
        let descriptor: BitcoinKeyDerivation.AccountDescriptor?
        let provider: BitcoinAccountDescriptorProviding
        let identifier: String

        init(
            wallet: MetaAccountModel,
            chain: ChainModel,
            provider: BitcoinAccountDescriptorProviding = BitcoinAccountDescriptorStore.shared
        ) {
            self.wallet = wallet
            self.provider = provider
            chainId = chain.chainId
            let account = provider.descriptor(for: wallet, chain: chain)
            descriptor = account
            let native = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) ?? ""
            let scope = [wallet.metaId, chain.chainId, account?.cacheAccount(native) ?? "address|" + native]
            let digest = CryptoKit.SHA256.hash(data: Data(scope.joined(separator: "|").utf8))
            identifier = Data(digest).base64EncodedString()
        }
    }

    private let sync: BitcoinTransactionHistorySync
    private let balance: BitcoinBalanceSync
    private let cache: BitcoinWalletBalanceCache
    private let scope: WalletScope?
    var cacheIdentifier: String? { scope?.identifier }

    init(
        client: BitcoinIndexerClientProtocol = BitcoinFailoverIndexerClient(),
        scope: WalletScope? = nil,
        cache: BitcoinWalletBalanceCache = .shared
    ) {
        self.scope = scope
        self.cache = cache
        balance = BitcoinBalanceSync(discovery: BitcoinReceiveDiscovery(client: client))
        sync = BitcoinTransactionHistorySync(client: client)
    }

    static func supports(chain: ChainModel) -> Bool {
        supportedChainIds.contains(chain.chainId.lowercased())
    }

    private func network(for chain: ChainModel) -> BitcoinIndexerNetwork {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.bitcoinTestnet.chainId, UniversalWalletRegistry.bitcoinTestnet.id:
            return .testnet
        default:
            return .mainnet
        }
    }

    private func historyBaseURL(for chain: ChainModel) -> String? {
        network(for: chain).defaultBaseURL.absoluteString
    }

    private func isSupportedBitcoinAsset(_ asset: AssetModel) -> Bool {
        asset.id.uppercased() == UniversalWalletRegistry.bitcoinMainnet.nativeAsset.id &&
            asset.symbol.uppercased() == UniversalWalletRegistry.bitcoinMainnet.nativeAsset.symbol &&
            asset.precision == UInt16(UniversalWalletRegistry.bitcoinMainnet.nativeAsset.decimals)
    }

    private func shouldFetch(filters: [WalletTransactionHistoryFilter]) -> Bool {
        filters.isEmpty || filters.contains { $0.type == .transfer && $0.selected }
    }

    private func createHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        pagination: Pagination
    ) -> BaseOperation<AssetTransactionPageData?> {
        AwaitOperation { [sync] in
            if let scope = self.scope {
                // Propagate a failed refresh instead of replacing valid cached rows with an empty page.
                return try await self.accountHistory(
                    scope: scope, asset: asset, chain: chain, address: address, pagination: pagination
                )
            }
            do {
                let page = try await self.fetchBitcoinHistoryPage(
                    sync: sync,
                    asset: asset,
                    chain: chain,
                    address: address,
                    pagination: pagination
                )

                return page
            } catch {
                return AssetTransactionPageData(transactions: [])
            }
        }
    }

    private func accountHistory(
        scope: WalletScope,
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        pagination: Pagination
    ) async throws -> AssetTransactionPageData {
        let network = network(for: chain)
        let baseURL = historyBaseURL(for: chain)
        let primary = try BitcoinIndexerRoutes.normalizeAddress(address, network: network)
        guard chain.chainId == scope.chainId,
              let shown = UniversalWalletAccountAddressResolver.address(for: chain, wallet: scope.wallet),
              shown.lowercased() == primary else { throw BitcoinTransactionHistoryError.invalidAddress }

        func requireCurrent() throws {
            try Task.checkCancellation()
            guard scope.provider.descriptor(for: scope.wallet, chain: chain) == scope.descriptor else {
                throw CancellationError()
            }
        }
        try requireCurrent()
        var discovery: BitcoinReceiveDiscoveryResult?
        if let descriptor = scope.descriptor {
            guard descriptor.purpose == .native,
                  descriptor.network == (network == .mainnet ? .mainnet : .testnet),
                  try descriptor.address(change: 0, index: 0) == primary,
                  let registry = UniversalWalletRegistry.bitcoinNetwork(for: chain.chainId) else {
                throw BitcoinTransactionHistoryError.invalidAddress
            }
            let key = BitcoinWalletBalanceCache.Key(
                walletId: scope.wallet.metaId, network: network, baseURL: baseURL,
                gapLimit: registry.defaultGapLimit, maxLookahead: BitcoinReceiveDiscovery.defaultMaxLookahead,
                account: descriptor.cacheAccount(primary)
            )
            let result = try await cache.value(for: key) { [balance] in
                try await balance.balance(descriptor: descriptor, baseURL: baseURL, gapLimit: registry.defaultGapLimit)
            }
            discovery = result.discovery
        }
        let page = try await sync.accountPage(
            .init(
                address: primary, network: network, baseURL: baseURL,
                discovery: discovery, scope: scope.identifier
            ),
            cursor: pagination.context?[Self.paginationLastSeenTxidKey],
            limit: pagination.count, requireCurrent: requireCurrent
        )
        return AssetTransactionPageData(
            transactions: page.entries.map { transactionData(from: $0, asset: asset) },
            context: page.nextLastSeenTxid.map { [Self.paginationLastSeenTxidKey: $0] }
        )
    }

    private func fetchBitcoinHistoryPage(
        sync: BitcoinTransactionHistorySync,
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        pagination: Pagination
    ) async throws -> AssetTransactionPageData {
        let requestedCount = pagination.count
        let page = try await sync.historyWindow(
            address: address,
            network: network(for: chain),
            baseURL: historyBaseURL(for: chain),
            lastSeenTxid: pagination.context?[Self.paginationLastSeenTxidKey]
        )

        let visibleEntries = Array(page.entries.prefix(requestedCount))
        let nextContext: PaginationContext?
        if page.entries.count > visibleEntries.count, let lastVisibleTxid = visibleEntries.last?.txid {
            nextContext = [Self.paginationLastSeenTxidKey: lastVisibleTxid]
        } else {
            nextContext = nil
        }

        return AssetTransactionPageData(
            transactions: visibleEntries.map { transactionData(from: $0, asset: asset) },
            context: nextContext
        )
    }

    private func transactionData(
        from entry: BitcoinTransactionHistoryEntry,
        asset: AssetModel
    ) -> AssetTransactionData {
        let amount = decimalFromSats(entry.amountSats, precision: asset.precision)
        let peerAddress = entry.outgoing ? entry.to : entry.from
        let fee = feeData(from: entry, asset: asset)
        let type: TransactionType = entry.outgoing ? .outgoing : .incoming

        return AssetTransactionData(
            transactionId: entry.txid,
            status: entry.confirmed ? .commited : .pending,
            assetId: asset.id,
            peerId: peerAddress,
            peerFirstName: nil,
            peerLastName: nil,
            peerName: peerAddress,
            details: "",
            amount: AmountDecimal(value: amount),
            fees: fee.map { [$0] } ?? [],
            timestamp: entry.timestamp,
            type: type.rawValue,
            reason: "",
            context: nil
        )
    }

    private func feeData(
        from entry: BitcoinTransactionHistoryEntry,
        asset: AssetModel
    ) -> AssetTransactionFee? {
        guard entry.outgoing, entry.feeSats > 0 else {
            return nil
        }

        let amount = decimalFromSats(entry.feeSats, precision: asset.precision)
        return AssetTransactionFee(
            identifier: asset.id,
            assetId: asset.id,
            amount: AmountDecimal(value: amount),
            context: nil
        )
    }

    private func decimalFromSats(_ sats: Int64, precision: UInt16) -> Decimal {
        guard sats > 0, precision <= UInt16(Int16.max), let value = BigUInt(String(sats)) else {
            return .zero
        }

        return Decimal.fromSubstrateAmount(value, precision: Int16(precision)) ?? .zero
    }

    private func emptyPage() -> CompoundOperationWrapper<AssetTransactionPageData?> {
        CompoundOperationWrapper.createWithResult(AssetTransactionPageData(transactions: []))
    }
}

extension BitcoinHistoryOperationFactory: HistoryOperationFactoryProtocol {
    func fetchTransactionHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        filters: [WalletTransactionHistoryFilter],
        pagination: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        guard
            pagination.count >= 1,
            isSupportedBitcoinAsset(asset),
            shouldFetch(filters: filters)
        else {
            return emptyPage()
        }

        let historyOperation = createHistoryOperation(
            asset: asset,
            chain: chain,
            address: address,
            pagination: pagination
        )

        return CompoundOperationWrapper(targetOperation: historyOperation)
    }
}
