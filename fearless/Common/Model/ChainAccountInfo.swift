import Foundation
import SSFModels

struct ChainAccountInfo {
    let chain: ChainModel
    let account: ChainAccountResponse

    func matchesWallet(_ wallet: MetaAccountModel) -> Bool {
        guard let expected = wallet.fetch(for: chain.accountRequest()) else { return false }
        return account.walletId == wallet.metaId &&
            account.chainId == chain.chainId &&
            account.addressPrefix == chain.addressPrefix &&
            account.isEthereumBased == chain.isEthereumBased &&
            account.accountId == expected.accountId &&
            account.publicKey == expected.publicKey &&
            account.cryptoType == expected.cryptoType &&
            account.isChainAccount == expected.isChainAccount &&
            account.legacyTonAddress == expected.legacyTonAddress
    }
}
