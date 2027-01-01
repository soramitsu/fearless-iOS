import Foundation
import WalletCore

struct Catalog: ChainCatalogServicing {
    static let bitcoinID = ChainID("bitcoin:mainnet")

    var network: NetworkServices? = nil
    struct Token: Decodable {
        let key, name, symbol: String
        let decimals: Int
        let priceID, minimum: String?
    }

    struct History: Decodable {
        let type, url: String
        var archiveURL: URL? = nil
    }
    struct SigningPins: Decodable {
        let balances, keepAlive, allowDeath: UInt8?
        let assets, assetKeepAlive, soraTransfer: UInt8?
        let extensions: [String]
    }

    struct Network: Decodable {
        var ton: TonNetwork? {
            TonNetwork.allCases.first { $0.chainID == id }
        }

        var iroha: IrohaConnectNetwork? {
            IrohaConnectNetwork.allCases.first { $0.chainID == id }
        }

        var ecosystem: Ecosystem {
            if ton != nil { return .ton }
            if iroha != nil { return .iroha }
            if id == .solanaMainnet { return .solana }
            if id == Catalog.bitcoinID { return .bitcoin }
            return evmID == nil ? .substrate : .evm
        }

        let id: ChainID
        let name, icon, accent: String
        let prefix: UInt16?
        let evmID: UInt64?
        let signing: SigningPins?
        let testnet: Bool
        let assets: [Token]
        let nodes: [ChainNode]
        let history: History?
        let explorer: Explorer?
    }

    /// Tokens with a coloured icon in `remote-config/production/icons/tokens/coloured/`.
    static let colouredTokenIcons: Set<String> = ["XOR", "VAL", "PSWAP", "DOT", "KSM", "WND", "ETH", "BNB", "POL", "USDT", "USDC", "SOL", "BTC", "TON"]

    static let networks: [Network] = {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([Network].self, from: data) else { return [] }
        return records
    }()

    static func chain(_ id: ChainID) throws -> Network {
        guard let chain = networks.first(where: { $0.id == id }) else { throw WalletError.unsupportedChain }
        return chain
    }

    func chains() async -> [Chain] {
        Self.networks.enumerated().map { order, network in
            Chain(
                id: network.id,
                name: network.name,
                ecosystem: network.ecosystem,
                isTestnet: network.testnet,
                ss58Prefix: network.prefix,
                evmChainID: network.evmID,
                nativeAssetID: .native(network.id),
                explorer: network.explorer,
                iconName: network.icon,
                accentHex: network.accent,
                sortOrder: order
            )
        }
    }

    func assets() async -> [Asset] {
        let registry = await network?.catalogRegistry() ?? SoraAssetRegistry.bundled
        return Self.networks.flatMap { network -> [Asset] in
            if network.id == .soraMainnet {
                let known = Dictionary(uniqueKeysWithValues: network.assets.map { ($0.key, $0) })
                return registry.tokens.map { token in
                    let id = token.assetID
                    let trusted = known[id.key]
                    return Asset(id: id, symbol: token.symbol, name: token.name, decimals: token.decimals,
                                 kind: id.isNative ? .native : .substrateAsset(id: token.id), priceID: trusted?.priceID,
                                 existentialDeposit: .zero(decimals: token.decimals), iconName: id.isNative ? network.icon : nil,
                                 tokenIconName: trusted?.symbol)
                }
            }
            return network.assets.map { token in
                let id = AssetID(chainID: network.id, key: token.key)
                let kind: AssetKind
                if id.isNative {
                    kind = .native
                } else if network.id == .solanaMainnet, token.key.hasPrefix("spl:") {
                    kind = .spl(mint: String(token.key.dropFirst(4)))
                } else if let master = TonJetton.master(id) {
                    kind = .jetton(master: master)
                } else if token.key.hasPrefix("asset:") {
                    kind = .substrateAsset(id: String(token.key.dropFirst(6)))
                } else {
                    kind = .erc20(contract: String(token.key.dropFirst(6)))
                }
                return Asset(
                    id: id,
                    symbol: token.symbol,
                    name: token.name,
                    decimals: token.decimals,
                    kind: kind,
                    priceID: token.priceID,
                    existentialDeposit: token.minimum.flatMap { TokenAmount(units: $0, decimals: token.decimals) },
                    iconName: id.isNative ? network.icon : nil,
                    isStablecoin: !id.isNative,
                    tokenIconName: [token.symbol.replacingOccurrences(of: "₮", with: "T")].first(where: Self.colouredTokenIcons.contains)
                )
            }
        }
    }
}
