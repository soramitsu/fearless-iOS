import RobinHood
import SSFModels
import TonSwift

enum AddressValidationResult: Equatable {
    case valid(String)
    case sameAddress(String)
    case invalid(String?)

    var isValid: Bool {
        switch self {
        case .valid:
            return true
        default:
            return false
        }
    }

    var isValidOrSame: Bool {
        switch self {
        case .valid, .sameAddress:
            return true
        default:
            return false
        }
    }
}

protocol AddressChainDefinerProtocol {
    func getPossibleChains(for address: String) async -> [ChainModel]?
    func validate(address: String?, for chain: ChainModel) -> AddressValidationResult
}

final class AddressChainDefiner {
    private let operationManager: OperationManagerProtocol
    private let chainModelRepository: AnyDataProviderRepository<ChainModel>
    private let wallet: MetaAccountModel

    init(
        operationManager: OperationManagerProtocol,
        chainModelRepository: AnyDataProviderRepository<ChainModel>,
        wallet: MetaAccountModel
    ) {
        self.operationManager = operationManager
        self.chainModelRepository = chainModelRepository
        self.wallet = wallet
    }

    func getPossibleChains(for address: String) async -> [ChainModel]? {
        let fetchOperation = chainModelRepository.fetchAllOperation(with: RepositoryFetchOptions())

        return await withCheckedContinuation { continuation in
            // Set before the operation is queued: a fetch that finishes first would never resume the caller.
            fetchOperation.completionBlock = {
                let chains = try? fetchOperation.extractNoCancellableResultData()
                let posssibleChains = chains?.filter { [weak self, address] chain in
                    guard let strongSelf = self else { return false }
                    guard strongSelf.chainIsEnabled(chain: chain) else {
                        return false
                    }
                    return strongSelf.validate(address: address, for: chain).isValidOrSame
                }
                continuation.resume(returning: posssibleChains)
            }

            operationManager.enqueue(operations: [fetchOperation], in: .transient)
        }
    }

    func validate(address: String?, for chain: ChainModel) -> AddressValidationResult {
        guard let address = address, address.isNotEmpty else {
            return .invalid(address)
        }

        if let universalResult = Self.validateUniversalAddress(
            address,
            for: chain,
            wallet: wallet
        ) {
            return universalResult
        }

        guard let accoundId = try? AddressFactory.accountId(from: address, chain: chain) else {
            return .invalid(address)
        }
        if accoundId == wallet.substrateAccountId || accoundId == wallet.ethereumAddress {
            return .sameAddress(address)
        }
        return .valid(address)
    }

    static func validateUniversalAddress(
        _ address: String,
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) -> AddressValidationResult? {
        if UniversalWalletRegistry.solanaNetwork(for: chain.chainId) != nil {
            return validateSolanaAddress(address, for: chain, wallet: wallet)
        }

        if chain.isTonCompatibilityChain, let network = TonChainSelection.network(for: chain) {
            return validateTonAddress(address, on: network, for: chain, wallet: wallet)
        }

        let network: BitcoinKeyDerivation.Network
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.bitcoinMainnet.chainId,
             UniversalWalletRegistry.bitcoinMainnet.id:
            network = .mainnet
        case UniversalWalletRegistry.bitcoinTestnet.chainId,
             UniversalWalletRegistry.bitcoinTestnet.id:
            network = .testnet
        default:
            return nil
        }

        // Any address type the wallet can pay (1…, 3…, bc1q…, bc1p…), on this network only.
        guard let normalizedAddress = BitcoinAddressSupport.recipient(address, network: network)?.address else {
            return .invalid(address)
        }

        let ownAddress = UniversalWalletAccountAddressResolver.address(
            for: chain,
            wallet: wallet
        )
        if ownAddress?.caseInsensitiveCompare(normalizedAddress) == .orderedSame {
            return .sameAddress(normalizedAddress)
        }

        return .valid(normalizedAddress)
    }

    /// A Solana recipient is a base58 key of 32 bytes. Whether that key may receive this
    /// transfer (a wallet, not a token account or a program) is checked on the chain before
    /// anything is signed.
    private static func validateSolanaAddress(
        _ address: String,
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) -> AddressValidationResult {
        guard let key = try? SolanaTransferTransactionBuilder.normalizeRecipientAddress(address) else {
            return .invalid(address)
        }
        if UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) == key {
            return .sameAddress(key)
        }
        return .valid(key)
    }

    /// A TON recipient in the form wallets show (EQ…, UQ…), checked exactly as the transfer checks it. That form says
    /// whether a payment may bounce, so it is passed on unchanged.
    private static func validateTonAddress(
        _ address: String,
        on network: TonTransferNetwork,
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) -> AddressValidationResult {
        let recipient = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (try? TonTransferTransactionBuilder.requiredBounceFlag(
            forRecipientAddress: recipient, network: network
        )) != nil, let account = try? TonSwift.Address.parse(recipient) else {
            return .invalid(address)
        }
        let own = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
            .flatMap { try? TonSwift.Address.parse($0) }
        return own == account ? .sameAddress(recipient) : .valid(recipient)
    }

    private func chainIsEnabled(chain: ChainModel) -> Bool {
        let chainAssets = chain.chainAssets
        let enabled = chainAssets.filter { chainAsset in
            AssetVisibilityPreferenceStore.isSelectable(
                walletId: wallet.metaId,
                chainAsset: chainAsset
            )
        }
        return enabled.isNotEmpty
    }
}
