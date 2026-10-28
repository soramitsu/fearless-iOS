import Foundation
import SSFStorageQueryKit
import SSFChainRegistry
import SSFNetwork
import SSFModels
import SSFUtils
import RobinHood
import BigInt
import IrohaCrypto
import SoraKeystore

protocol AccountInfoRemoteService {
    func fetchAccountInfos(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?]

    func fetchAccountInfo(
        for chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) async throws -> AccountInfo?
}

protocol AccountInfoLastKnownBalanceProviding {
    func lastKnownAccountInfos(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) -> [ChainAssetId: AccountInfo?]
}

struct RemoteAccountInfoUpdatedEvent: EventProtocol {
    let walletId: MetaAccountId
    let chainId: ChainModel.Id

    func accept(visitor: EventVisitorProtocol) {
        visitor.processRemoteAccountInfoUpdated(event: self)
    }
}

/// Durable last-known balances for remote ecosystems that do not use the
/// Substrate account-info repository. Values are keyed by wallet + AssetKey;
/// display symbols never participate. A failed scan only reads this store and
/// never writes zero into it.
enum RemoteLastKnownBalanceStore {
    private static let prefix = "portfolio.remote.last_known_balance"
    private static let lock = NSLock()

    static func save(
        _ accountInfos: [ChainAssetId: AccountInfo?],
        chain: ChainModel,
        walletId: MetaAccountId,
        userDefaults: UserDefaults = .standard
    ) {
        lock.lock()

        chain.chainAssets.forEach { chainAsset in
            guard let wrapped = accountInfos[chainAsset.chainAssetId],
                  let accountInfo = wrapped else {
                // Nil means unsupported or malformed, not an authoritative
                // zero. Successful scanners materialize omissions as zero.
                return
            }
            userDefaults.set(
                accountInfo.data.sendAvailable.description,
                forKey: key(walletId: walletId, assetKey: chainAsset.assetKey)
            )
        }
        lock.unlock()

        EventCenter.shared.notify(
            with: RemoteAccountInfoUpdatedEvent(
                walletId: walletId,
                chainId: chain.chainId
            )
        )
    }

    static func load(
        chain: ChainModel,
        walletId: MetaAccountId,
        userDefaults: UserDefaults = .standard
    ) -> [ChainAssetId: AccountInfo?] {
        lock.lock()
        defer { lock.unlock() }

        return Dictionary(uniqueKeysWithValues: chain.chainAssets.compactMap { chainAsset in
            guard let raw = userDefaults.string(
                forKey: key(walletId: walletId, assetKey: chainAsset.assetKey)
            ), let amount = BigUInt(raw, radix: 10) else {
                return nil
            }
            return (chainAsset.chainAssetId, Optional(AccountInfo(ethBalance: amount)))
        })
    }

    private static func key(walletId: MetaAccountId, assetKey: AssetKey) -> String {
        [prefix, walletId, assetKey.ecosystem, assetKey.chainId, assetKey.assetId]
            .joined(separator: ":")
    }
}

protocol SolanaBalanceSyncing {
    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        baseURL: String?,
        includeTokenMetadata: Bool
    ) async throws -> SolanaBalanceSyncResult
}

extension SolanaBalanceSync: SolanaBalanceSyncing {}

protocol BitcoinBalanceSyncing {
    func balance(
        mnemonic: String,
        passphrase: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String?,
        gapLimit: Int?,
        maxLookahead: Int
    ) async throws -> BitcoinBalanceSyncResult

    func balance(
        address: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String?
    ) async throws -> BitcoinAddressBalanceResult
}

extension BitcoinBalanceSync: BitcoinBalanceSyncing {}

extension BitcoinBalanceSyncing {
    func balance(
        address _: String,
        network _: BitcoinKeyDerivation.Network,
        baseURL _: String?
    ) async throws -> BitcoinAddressBalanceResult {
        throw ConvenienceError(error: "Direct Bitcoin address discovery is unavailable")
    }
}

protocol UniversalWalletMnemonicProviding {
    func mnemonic(for wallet: MetaAccountModel, chain: ChainModel) throws -> String?
    func tonSigningCredentials(for wallet: MetaAccountModel, chain: ChainModel) throws -> TonSigningCredentials
}

extension UniversalWalletMnemonicProviding {
    func tonSigningCredentials(for wallet: MetaAccountModel, chain: ChainModel) throws -> TonSigningCredentials {
        guard let mnemonic = try mnemonic(for: wallet, chain: chain) else { throw TonSendServiceError.invalidAccount }
        return TonSigningCredentials(mnemonic: mnemonic)
    }
}

protocol BitcoinMnemonicProviding: UniversalWalletMnemonicProviding {}

protocol UniversalWalletRootMnemonicProviding {
    func rootMnemonic(for wallet: MetaAccountModel) throws -> String?
}

final class KeychainUniversalWalletMnemonicProvider:
    BitcoinMnemonicProviding,
    UniversalWalletRootMnemonicProviding {
    private let keystore: KeystoreProtocol

    init(keystore: KeystoreProtocol = Keychain()) {
        self.keystore = keystore
    }

    func tonSigningCredentials(for wallet: MetaAccountModel, chain: ChainModel) throws -> TonSigningCredentials {
        if let legacy = wallet.legacyTonAccount, chain.isTonCompatibilityChain {
            return try legacy.signingCredentials(keystore: keystore, metaId: wallet.metaId)
        }
        guard let mnemonic = try mnemonic(for: wallet, chain: chain) else { throw TonSendServiceError.invalidAccount }
        return TonSigningCredentials(mnemonic: mnemonic)
    }

    func mnemonic(for wallet: MetaAccountModel, chain: ChainModel) throws -> String? {
        if let legacy = wallet.legacyTonAccount, chain.isTonCompatibilityChain {
            return try legacy.mnemonic(from: keystore.fetchKey(for: KeystoreTagV2.entropyTagForMetaId(wallet.metaId))).toString()
        }
        let accountResponse = wallet.fetch(for: chain.accountRequest())

        if let rootMnemonic = try rootMnemonic(for: wallet) {
            guard let accountResponse, accountResponse.isChainAccount else {
                return rootMnemonic
            }

            if mnemonicMatches(
                rootMnemonic,
                chainId: chain.chainId,
                publicKey: accountResponse.publicKey
            ) {
                return rootMnemonic
            }
        }

        // Compatibility only for accounts created by older releases with a
        // chain-specific phrase. New provisioning never writes this entropy.
        if accountResponse?.isChainAccount == true,
           let accountMnemonic = try mnemonicIfPresent(
               metaId: wallet.metaId,
               accountId: accountResponse?.accountId
           ) {
            return mnemonicMatches(
                accountMnemonic,
                chainId: chain.chainId,
                publicKey: accountResponse?.publicKey
            ) ? accountMnemonic : nil
        }

        return nil
    }

    func rootMnemonic(for wallet: MetaAccountModel) throws -> String? {
        guard wallet.substrateAccountId != nil else { return nil }
        if let rootMnemonic = try mnemonicIfPresent(
            metaId: wallet.metaId,
            accountId: nil
        ) {
            return rootMnemonic
        }

        guard try usesRawWalletSeedBridge(metaId: wallet.metaId),
              let walletSeed = try walletSeedIfPresent(metaId: wallet.metaId)
        else {
            return nil
        }

        return try UniversalWalletSeedBridge.mnemonic(fromWalletSeed: walletSeed)
    }

    private func mnemonicIfPresent(
        metaId: MetaAccountId,
        accountId: AccountId?
    ) throws -> String? {
        let entropyTag = KeystoreTagV2.entropyTagForMetaId(
            metaId,
            accountId: accountId
        )

        do {
            let entropy = try keystore.fetchKey(for: entropyTag)
            return try IRMnemonicCreator().mnemonic(fromEntropy: entropy).toString()
        } catch KeystoreError.noKeyFound {
            return nil
        }
    }

    private func walletSeedIfPresent(metaId: MetaAccountId) throws -> Data? {
        let seedTag = KeystoreTagV2.substrateSeedTagForMetaId(metaId)

        do {
            return try keystore.fetchKey(for: seedTag)
        } catch KeystoreError.noKeyFound {
            return nil
        }
    }

    private func usesRawWalletSeedBridge(metaId: MetaAccountId) throws -> Bool {
        let sourceTag = KeystoreTagV2.universalWalletSecretSourceTagForMetaId(metaId)

        do {
            let source = try keystore.fetchKey(for: sourceTag)
            return String(data: source, encoding: .utf8) == UniversalWalletSeedBridge.contract
        } catch KeystoreError.noKeyFound {
            return false
        }
    }

    private func mnemonicMatches(
        _ mnemonic: String,
        chainId: ChainModel.Id,
        publicKey: Data?
    ) -> Bool {
        guard let publicKey else {
            return false
        }

        let derivedPublicKey: Data?
        switch UniversalWalletChainAccountSupport.canonicalChainId(for: chainId) {
        case UniversalWalletRegistry.bitcoinMainnet.chainId:
            derivedPublicKey = try? BitcoinKeyDerivation.deriveAccount(
                mnemonic: mnemonic,
                network: .mainnet
            ).publicKey
        case UniversalWalletRegistry.bitcoinTestnet.chainId:
            derivedPublicKey = try? BitcoinKeyDerivation.deriveAccount(
                mnemonic: mnemonic,
                network: .testnet
            ).publicKey
        case UniversalWalletRegistry.solanaMainnet.chainId,
             UniversalWalletRegistry.solanaDevnet.chainId:
            derivedPublicKey = try? SolanaKeyDerivation.deriveAccount(mnemonic: mnemonic).publicKey
        case UniversalWalletRegistry.tonMainnetRegistryEntry.chainId:
            derivedPublicKey = try? TonKeyDerivation.deriveAccount(mnemonic: mnemonic).publicKey
        case UniversalWalletRegistry.taira.chainId,
             UniversalWalletRegistry.nexus.chainId:
            derivedPublicKey = try? IrohaKeyDerivation.deriveAccount(mnemonic: mnemonic).publicKey
        default:
            return false
        }

        return derivedPublicKey == publicKey
    }
}
