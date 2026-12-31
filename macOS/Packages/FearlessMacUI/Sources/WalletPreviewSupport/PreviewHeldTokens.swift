import Foundation
import WalletCore

/// Solana tokens the sample wallet holds although no catalog lists them: a known
/// one, one that only its maker vouches for, and one reported as a scam.
struct PreviewHeldTokenService: HeldTokenServicing {
    let store: PreviewStore

    var heldTokenChains: Set<ChainID> { [.solanaMainnet] }

    func heldTokens(of _: WalletID, on _: ChainID) async -> HeldTokens {
        await store.pause(scale: 1.4)
        let fails = store.scenario.failingChains.contains(.solanaMainnet)
        let balances = PreviewCatalog.heldTokens.map { asset, units in
            AssetBalance(assetID: asset.id, total: units, transferable: units, locked: .zero(decimals: asset.decimals),
                         updatedAt: fails ? Date().addingTimeInterval(-90000) : Date(), isCurrent: !fails)
        }
        return HeldTokens(assets: PreviewCatalog.heldTokens.map(\.asset),
                          balances: Dictionary(uniqueKeysWithValues: balances.map { ($0.assetID, $0) }),
                          problem: fails ? .network("The tokens of this account could not be listed.") : nil)
    }
}

public extension PreviewCatalog {
    static let bonk = heldToken("DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263", "BONK", "Bonk", 5, .verified)
    static let copiedUSDC = heldToken("3mg7sM6RFEBHiiFotFNfvteH1WdFcc9cujKuPaqZdfDz", "USDC", "USD Coin", 6, .unverified)
    static let airdrop = heldToken("3qbR1eZRqXUWroWKKYhbDmR3FfqTHfqSU8zZSxtANzYh", "GIFT", "Claim at gift.example", 0, .flagged)

    internal static let heldTokens: [(asset: Asset, units: TokenAmount)] = [
        (bonk, TokenAmount(units: "125000000000", decimals: 5) ?? .zero(decimals: 5)),
        (copiedUSDC, TokenAmount(units: "5000000000", decimals: 6) ?? .zero(decimals: 6)),
        (airdrop, TokenAmount(units: "1000", decimals: 0) ?? .zero(decimals: 0))
    ]

    private static func heldToken(_ mint: String, _ symbol: String, _ name: String, _ decimals: Int, _ trust: AssetTrust) -> Asset {
        Asset(id: AssetID(chainID: .solanaMainnet, key: "spl:" + mint), symbol: symbol, name: name, decimals: decimals, kind: .spl(mint: mint), trust: trust)
    }
}
