import Foundation
import SSFModels

enum UniversalWalletAccountAddressResolver {
    static func address(for chain: ChainModel, wallet: MetaAccountModel) -> AccountAddress? {
        if chain.chainId == TonChainSelection.testnetChainId {
            return wallet.fetch(for: chain.accountRequest())?.toAddress()
        }
        if UniversalWalletChainAccountSupport.chainId(chain.chainId, matches: TonChainSelection.mainnetChainId),
           let legacyTonAccount = wallet.legacyTonAccount {
            return legacyTonAccount.address
        }
        guard !UniversalWalletChainAccountSupport.isNonCanonicalIrohaIdentity(chain.chainId) else { return nil }
        if UniversalWalletChainAccountSupport.exactIrohaNetwork(for: chain.chainId) != nil {
            return wallet.fetch(for: chain.accountRequest())?.toAddress()
        }
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(chain.chainId) {
            guard let account = wallet.chainAccounts.first(where: {
                guard UniversalWalletChainAccountSupport.chainId(
                    $0.chainId,
                    matches: chain.chainId
                ) else {
                    return false
                }

                if UniversalWalletRegistry.bitcoinNetwork(for: chain.chainId) != nil {
                    return UniversalWalletChainAccountSupport.isValidBitcoinAccount(
                        $0,
                        chainId: chain.chainId
                    )
                }

                if UniversalWalletRegistry.solanaNetwork(for: chain.chainId) != nil {
                    return UniversalWalletChainAccountSupport.isValidSolanaAccount(
                        $0,
                        chainId: chain.chainId
                    )
                }

                return true
            }) else {
                return nil
            }

            return UniversalWalletChainAccountSupport.address(
                for: chain.chainId,
                publicKey: account.publicKey
            )
        } else {
            return wallet.fetch(for: chain.accountRequest())?.toAddress()
        }
    }
}

enum UniversalWalletChainAccountSupport {
    // Keep the exact storage and protocol identifiers used by existing wallets.
    // An untrusted spelling must not fall through to another account or ecosystem.
    static func exactIrohaNetwork(for chainId: String) -> UniversalWalletRegistry.IrohaNetwork? {
        for network in [UniversalWalletRegistry.taira, UniversalWalletRegistry.nexus] {
            if chainId == network.chainId || chainId == network.protocolChainId || chainId == network.id {
                return network
            }
        }
        return nil
    }

    static func isNonCanonicalIrohaIdentity(_ chainId: String) -> Bool {
        exactIrohaNetwork(for: chainId) == nil && irohaNetworkForRejection(chainId) != nil
    }

    // Used only to refuse conflicting spellings, never to choose a wallet key.
    static func irohaNetworkForRejection(_ chainId: String) -> UniversalWalletRegistry.IrohaNetwork? {
        exactIrohaNetwork(for: chainId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func hasValidDedicatedAccount(
        in wallet: MetaAccountModel,
        for chainId: ChainModel.Id
    ) -> Bool {
        guard !isNonCanonicalIrohaIdentity(chainId) else { return false }
        if chainId == TonChainSelection.testnetChainId {
            return wallet.fetch(for: UniversalWalletRegistry.tonTestnetChainModel.accountRequest()) != nil
        }
        if self.chainId(chainId, matches: TonChainSelection.mainnetChainId), wallet.legacyTonAccount != nil {
            return true
        }
        if self.chainId(chainId, matches: UniversalWalletRegistry.nexus.chainId) {
            return wallet.fetch(for: UniversalWalletRegistry.minamotoChainModel.accountRequest()) != nil
        }
        if self.chainId(chainId, matches: UniversalWalletRegistry.taira.chainId) {
            return UniversalWalletSlot.taira.storedAccount(in: wallet) != nil
        }
        return wallet.chainAccounts.contains { account in
            guard self.chainId(account.chainId, matches: chainId) else {
                return false
            }

            if UniversalWalletRegistry.bitcoinNetwork(for: chainId) != nil {
                return isValidBitcoinAccount(account, chainId: chainId)
            }

            if UniversalWalletRegistry.solanaNetwork(for: chainId) != nil {
                return isValidSolanaAccount(account, chainId: chainId)
            }

            return address(for: chainId, publicKey: account.publicKey) != nil
        }
    }

    static func isValidBitcoinAccount(
        _ account: ChainAccountModel,
        chainId: ChainModel.Id = UniversalWalletRegistry.bitcoinMainnet.chainId
    ) -> Bool {
        self.chainId(account.chainId, matches: chainId) &&
            account.cryptoType == CryptoType.ecdsa.rawValue &&
            !account.ethereumBased &&
            account.accountId == account.publicKey &&
            account.publicKey.count == 33 &&
            address(for: chainId, publicKey: account.publicKey) != nil
    }

    /// A Solana account is an ed25519 public key that is its own account id.
    static func isValidSolanaAccount(
        _ account: ChainAccountModel,
        chainId: ChainModel.Id = UniversalWalletRegistry.solanaMainnet.chainId
    ) -> Bool {
        self.chainId(account.chainId, matches: chainId) &&
            account.cryptoType == CryptoType.ed25519.rawValue &&
            !account.ethereumBased &&
            account.accountId == account.publicKey &&
            account.publicKey.count == 32 &&
            address(for: chainId, publicKey: account.publicKey) != nil
    }

    static func isValidTairaAccount(_ account: ChainAccountModel) -> Bool {
        chainId(account.chainId, matches: UniversalWalletRegistry.taira.chainId) &&
            account.cryptoType == CryptoType.ed25519.rawValue &&
            !account.ethereumBased &&
            account.accountId == account.publicKey &&
            account.publicKey.count == 32 &&
            address(
                for: UniversalWalletRegistry.taira.chainId,
                publicKey: account.publicKey
            ) != nil
    }

    static func isUniversalWalletChain(_ chainId: String) -> Bool {
        equivalentChainIds(for: chainId) != nil
    }

    /// Returns the stable storage identity for a universal-wallet chain alias.
    ///
    /// Non-universal chain identifiers are intentionally returned unchanged:
    /// their alias semantics belong to the remote registry and must not be
    /// guessed during migration or stored-wallet validation.
    static func canonicalChainId(for chainId: String) -> String {
        switch chainId.lowercased() {
        case UniversalWalletRegistry.bitcoinMainnet.chainId,
             UniversalWalletRegistry.bitcoinMainnet.id:
            return UniversalWalletRegistry.bitcoinMainnet.chainId
        case UniversalWalletRegistry.bitcoinTestnet.chainId,
             UniversalWalletRegistry.bitcoinTestnet.id:
            return UniversalWalletRegistry.bitcoinTestnet.chainId
        case UniversalWalletRegistry.solanaMainnet.chainId,
             UniversalWalletRegistry.solanaMainnet.id:
            return UniversalWalletRegistry.solanaMainnet.chainId
        case UniversalWalletRegistry.solanaDevnet.chainId,
             UniversalWalletRegistry.solanaDevnet.id:
            return UniversalWalletRegistry.solanaDevnet.chainId
        case TonChainSelection.mainnetChainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.id:
            return UniversalWalletRegistry.tonMainnetRegistryEntry.chainId
        case UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.taira.protocolChainId,
             UniversalWalletRegistry.taira.id:
            return UniversalWalletRegistry.taira.chainId
        case UniversalWalletRegistry.nexus.chainId,
             UniversalWalletRegistry.nexus.id:
            return UniversalWalletRegistry.nexus.chainId
        default:
            return chainId
        }
    }

    static func chainId(_ storedChainId: String, matches requestedChainId: String) -> Bool {
        if let network = exactIrohaNetwork(for: requestedChainId) {
            return exactIrohaNetwork(for: storedChainId) == network
        }
        if isNonCanonicalIrohaIdentity(requestedChainId) { return false }
        guard let equivalentIds = equivalentChainIds(for: requestedChainId) else {
            return storedChainId == requestedChainId
        }

        return equivalentIds.contains(storedChainId.lowercased())
    }

    static func address(for chainId: String, publicKey: Data) -> AccountAddress? {
        guard !isNonCanonicalIrohaIdentity(chainId) else { return nil }
        switch chainId.lowercased() {
        case UniversalWalletRegistry.bitcoinMainnet.chainId, UniversalWalletRegistry.bitcoinMainnet.id:
            return bitcoinAddress(fromPublicKey: publicKey, network: .mainnet)
        case UniversalWalletRegistry.bitcoinTestnet.chainId, UniversalWalletRegistry.bitcoinTestnet.id:
            return bitcoinAddress(fromPublicKey: publicKey, network: .testnet)
        case UniversalWalletRegistry.solanaMainnet.chainId, UniversalWalletRegistry.solanaMainnet.id,
             UniversalWalletRegistry.solanaDevnet.chainId, UniversalWalletRegistry.solanaDevnet.id:
            return solanaAddress(fromPublicKey: publicKey)
        case TonChainSelection.mainnetChainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.id:
            return tonAddress(fromPublicKey: publicKey)
        case TonChainSelection.testnetChainId, "ton:testnet", "ton-testnet":
            return try? TonAddressCodec.v4R2Addresses(publicKey: publicKey).testnetNonBounceable
        case UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.taira.protocolChainId, UniversalWalletRegistry.taira.id:
            return irohaAddress(
                fromPublicKey: publicKey,
                chainDiscriminant: UniversalWalletRegistry.taira.chainDiscriminant
            )
        case UniversalWalletRegistry.nexus.chainId, UniversalWalletRegistry.nexus.id:
            return irohaAddress(
                fromPublicKey: publicKey,
                chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
            )
        default:
            return nil
        }
    }

    private static func equivalentChainIds(for chainId: String) -> Set<String>? {
        switch chainId.lowercased() {
        case TonChainSelection.testnetChainId, "ton:testnet", "ton-testnet":
            return [TonChainSelection.testnetChainId, "ton:testnet", "ton-testnet"]
        case UniversalWalletRegistry.bitcoinMainnet.chainId, UniversalWalletRegistry.bitcoinMainnet.id:
            return [
                UniversalWalletRegistry.bitcoinMainnet.chainId,
                UniversalWalletRegistry.bitcoinMainnet.id
            ]
        case UniversalWalletRegistry.bitcoinTestnet.chainId, UniversalWalletRegistry.bitcoinTestnet.id:
            return [
                UniversalWalletRegistry.bitcoinTestnet.chainId,
                UniversalWalletRegistry.bitcoinTestnet.id
            ]
        case UniversalWalletRegistry.solanaMainnet.chainId, UniversalWalletRegistry.solanaMainnet.id:
            return [
                UniversalWalletRegistry.solanaMainnet.chainId,
                UniversalWalletRegistry.solanaMainnet.id
            ]
        case UniversalWalletRegistry.solanaDevnet.chainId, UniversalWalletRegistry.solanaDevnet.id:
            return [
                UniversalWalletRegistry.solanaDevnet.chainId,
                UniversalWalletRegistry.solanaDevnet.id
            ]
        case TonChainSelection.mainnetChainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
             UniversalWalletRegistry.tonMainnetRegistryEntry.id:
            return [
                TonChainSelection.mainnetChainId,
                UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
                UniversalWalletRegistry.tonMainnetRegistryEntry.id
            ]
        case UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.taira.protocolChainId, UniversalWalletRegistry.taira.id:
            return [
                UniversalWalletRegistry.taira.chainId,
                UniversalWalletRegistry.taira.protocolChainId,
                UniversalWalletRegistry.taira.id
            ]
        case UniversalWalletRegistry.nexus.chainId, UniversalWalletRegistry.nexus.id:
            return [
                UniversalWalletRegistry.nexus.chainId,
                UniversalWalletRegistry.nexus.id
            ]
        default:
            return nil
        }
    }

    private static func bitcoinAddress(
        fromPublicKey publicKey: Data,
        network: BitcoinKeyDerivation.Network
    ) -> AccountAddress? {
        let indexerNetwork: BitcoinIndexerNetwork = network == .mainnet ? .mainnet : .testnet

        guard
            let address = try? BitcoinKeyDerivation.address(fromPublicKey: publicKey, network: network),
            let normalizedAddress = try? BitcoinIndexerRoutes.normalizeAddress(address, network: indexerNetwork)
        else {
            return nil
        }

        return normalizedAddress
    }

    private static func solanaAddress(fromPublicKey publicKey: Data) -> AccountAddress? {
        guard
            let address = try? SolanaKeyDerivation.address(fromPublicKey: publicKey),
            (try? SolanaIndexerRoutes.balancesURL(wallet: address)) != nil
        else {
            return nil
        }

        return address
    }

    private static func tonAddress(fromPublicKey publicKey: Data) -> AccountAddress? {
        try? TonAddressCodec.v4R2Addresses(publicKey: publicKey).nonBounceable
    }

    private static func irohaAddress(
        fromPublicKey publicKey: Data,
        chainDiscriminant: Int
    ) -> AccountAddress? {
        let publicKeyHex = publicKey.map { String(format: "%02x", $0) }.joined()
        guard
            let address = try? IrohaAddressCodec.encode(
                publicKeyHex: publicKeyHex,
                chainDiscriminant: chainDiscriminant
            ),
            (try? IrohaAddressCodec.parse(
                address,
                expectedDiscriminant: chainDiscriminant
            )) != nil
        else {
            return nil
        }

        return address
    }
}
