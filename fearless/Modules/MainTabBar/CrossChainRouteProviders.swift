import UIKit
import SoraKeystore
import SSFModels

struct CrossChainOriginRoute: Equatable {
    let providerId: String
    let chainAsset: ChainAsset
    let canSign: Bool
    let unavailableReason: String?
    let protocolName: String
    let destinationNames: [String]
    let minimumDisplay: String
    let feeDisplay: String
    let estimatedTimeDisplay: String
    let warnings: [String]
    let reviewedContext: ReviewedCrossChainRouteContext
}

struct ReviewedCrossChainRouteContext: Equatable {
    let routeId: String
    let providerId: String
    let originChainId: ChainModel.Id
    let originAssetId: AssetModel.Id
    let originPrecision: UInt16
    let destinationChainIds: Set<ChainModel.Id>

    init(definition: ReviewedXcmRouteDefinition, providerId: String) {
        routeId = [
            providerId,
            definition.originChainId,
            definition.originAssetId,
            definition.xcmAssetId,
            definition.destinationChainIds.sorted().joined(separator: ","),
            definition.execution.fingerprint
        ].joined(separator: ":")
        self.providerId = providerId
        originChainId = definition.originChainId
        originAssetId = definition.originAssetId
        originPrecision = definition.originPrecision
        destinationChainIds = definition.destinationChainIds
    }

    func validates(origin: ChainAsset, destination: ChainModel? = nil) -> Bool {
        guard origin.chain.chainId == originChainId,
              origin.asset.id == originAssetId,
              origin.asset.precision == originPrecision,
              ReviewedXcmRouteRegistry.definition(for: self)?.execution
                  .validates(origin: origin, destination: destination) == true else { return false }
        return destination.map { destinationChainIds.contains($0.chainId) } ?? true
    }
}

protocol CrossChainRouteProvider {
    var identifier: String { get }
    var displayName: String { get }
    var unavailableReason: String { get }
    var reviewedUnavailableRoutes: [ReviewedUnavailableCrossChainRouteDefinition] { get }

    func origins(
        wallet: MetaAccountModel,
        chains: [ChainModel]
    ) -> [CrossChainOriginRoute]
}

struct CrossChainProviderCapability: Equatable {
    let identifier: String
    let displayName: String
    let isAvailable: Bool
    let reason: String?
}

/// Only the exact SORA `bridgeProxy.burn` and Liberland
/// `soraBridgeApp.burn` descriptors below are executable. Other bridge/XCM
/// directions remain explicit unavailable provider states.
enum ReviewedXcmExecutionAuthority {
    static let isAvailable = true
    static let unavailableReason = "No exact reviewed SORA or Liberland bridge call is available for this wallet and current production registry."
}

extension CrossChainRouteProvider {
    var reviewedUnavailableRoutes: [ReviewedUnavailableCrossChainRouteDefinition] {
        []
    }

    func capability(for routes: [CrossChainOriginRoute]) -> CrossChainProviderCapability {
        CrossChainProviderCapability(
            identifier: identifier,
            displayName: displayName,
            isAvailable: !routes.isEmpty,
            reason: routes.isEmpty ? unavailableReason : nil
        )
    }
}

struct ReviewedXcmRouteDefinition: Equatable {
    let originChainId: ChainModel.Id
    /// Canonical asset row in the origin chain catalog.
    let originAssetId: AssetModel.Id
    /// Separately reviewed identity in the bundled XCM registry. This is not
    /// assumed to equal the origin catalog row ID.
    let xcmAssetId: AssetModel.Id
    let originSymbol: String
    let originPrecision: UInt16
    let destinationChainIds: Set<ChainModel.Id>
    let minimumDisplay: String
    let feeDisplay: String
    let estimatedTimeDisplay: String
    let warnings: [String]
    let execution: ReviewedCrossChainExecutionDescriptor
}

enum ReviewedCrossChainSubNetwork: String, Equatable {
    case kusama
    case polkadot
    case liberland
    case soraMainnet
}

enum ReviewedCrossChainRecipientDescriptor: Equatable {
    case relay(accountNetwork: ReviewedCrossChainSubNetwork)
    case parachain(paraId: UInt32, accountNetwork: ReviewedCrossChainSubNetwork)
    case liberland
    case sora

    var fingerprint: String {
        switch self {
        case let .relay(network):
            return "relay-\(network.rawValue)"
        case let .parachain(paraId, network):
            return "parachain-\(paraId)-\(network.rawValue)"
        case .liberland:
            return "liberland"
        case .sora:
            return "sora"
        }
    }
}

enum ReviewedCrossChainRuntimeCall: String, Equatable {
    case soraBridgeProxyBurn
    case liberlandSoraBridgeAppBurn

    var requestedModuleName: String {
        switch self {
        case .soraBridgeProxyBurn: return "bridgeProxy"
        case .liberlandSoraBridgeAppBurn: return "soraBridgeApp"
        }
    }

    var requestedCallName: String {
        "burn"
    }
}

enum ReviewedCrossChainRuntimeAssetDescriptor: Equatable {
    case soraAsset(currencyId: String)
    case liberlandAsset(currencyId: String)
    case liberlandNativeLLD

    var fingerprint: String {
        switch self {
        case let .soraAsset(currencyId):
            return "sora:\(currencyId.lowercased())"
        case let .liberlandAsset(currencyId):
            return "liberland-asset:\(currencyId)"
        case .liberlandNativeLLD:
            return "liberland-native-lld"
        }
    }

    func canonicalAssetId(originCatalogId: AssetModel.Id) -> AssetModel.Id {
        switch self {
        case let .soraAsset(currencyId), let .liberlandAsset(currencyId):
            return currencyId
        case .liberlandNativeLLD:
            return originCatalogId
        }
    }

    func validates(_ asset: AssetModel) -> Bool {
        switch self {
        case let .soraAsset(currencyId), let .liberlandAsset(currencyId):
            return asset.currencyId?.caseInsensitiveCompare(currencyId) == .orderedSame
        case .liberlandNativeLLD:
            return asset.currencyId == nil
        }
    }
}

struct ReviewedCrossChainExecutionDescriptor: Equatable {
    let runtimeCall: ReviewedCrossChainRuntimeCall
    let asset: ReviewedCrossChainRuntimeAssetDescriptor
    let destinationChainId: ChainModel.Id
    let network: ReviewedCrossChainSubNetwork
    let recipient: ReviewedCrossChainRecipientDescriptor
    /// Base units of the origin representation. A missing value means that the
    /// reviewed registry currently declares no minimum for this exact asset.
    let minimumAmount: String?

    var fingerprint: String {
        [
            runtimeCall.rawValue,
            asset.fingerprint,
            destinationChainId.lowercased(),
            network.rawValue,
            recipient.fingerprint,
            minimumAmount ?? "none"
        ].joined(separator: "|")
    }

    func validates(origin: ChainAsset, destination: ChainModel?) -> Bool {
        guard asset.validates(origin.asset) else {
            return false
        }
        guard let destination else { return true }
        guard destination.chainId == destinationChainId,
              destination.chainBaseType == .substrate else { return false }

        switch recipient {
        case .relay:
            return destination.paraId == nil
        case let .parachain(paraId, _):
            return destination.paraId.flatMap(UInt32.init) == paraId
        case .liberland:
            return destination.chainId == ReviewedXcmRouteRegistry.liberlandChainId
        case .sora:
            return destination.chainId == ReviewedXcmRouteRegistry.soraChainId
        }
    }
}

enum ReviewedXcmRouteRegistry {
    static let soraChainId = "7e4e32d0feafd4f9c9414b0be86373f9a1efa904809b683453a9af6856d38ad5"
    static let liberlandChainId = "6bd89e052d67a45bb60a9a23e8581053d5e0d619f15cb9865946937e690c42d6"

    static let routes: [ReviewedXcmRouteDefinition] = [
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "5416b261-a759-4ba6-bc83-ea79a83c5101",
            xcmAssetId: "5416b261-a759-4ba6-bc83-ea79a83c5101",
            originSymbol: "KSM",
            originPrecision: 18,
            destinationChainIds: ["b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["The destination account must be able to receive KSM."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x00117b0fa73c4672e03a7d9d774e3b3f91beb893e93d9a8d0430295f44225db8"
                ),
                destinationChainId: "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe",
                network: .kusama,
                recipient: .relay(accountNetwork: .kusama),
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "cd092a5a-4eb6-4318-9f11-4bf8454d67a2",
            xcmAssetId: "cd092a5a-4eb6-4318-9f11-4bf8454d67a2",
            originSymbol: "DOT",
            originPrecision: 18,
            destinationChainIds: ["91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"],
            minimumDisplay: "1.1 DOT",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["The destination account must be able to receive DOT."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x0003b1dbee890acfb1b3bc12d1bb3b4295f52755423f84d1751b2545cebf000b"
                ),
                destinationChainId: "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3",
                network: .polkadot,
                recipient: .relay(accountNetwork: .polkadot),
                minimumAmount: "1100000000000000000"
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "fb88fa55-b8c8-4ff1-afa8-f72a86a238a4",
            xcmAssetId: "fb88fa55-b8c8-4ff1-afa8-f72a86a238a4",
            originSymbol: "ACA",
            originPrecision: 18,
            destinationChainIds: ["fc41b9bd8ef8fe53d58c7ea67c794c7ec9a73daf05e6d54b14ff6342c99ba64c"],
            minimumDisplay: "1.1 ACA",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["The destination account must be able to receive ACA."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x001ddbe1a880031da72f7ea421260bec635fa7d1aa72593d5412795408b6b2ba"
                ),
                destinationChainId: "fc41b9bd8ef8fe53d58c7ea67c794c7ec9a73daf05e6d54b14ff6342c99ba64c",
                network: .polkadot,
                recipient: .parachain(paraId: 2000, accountNetwork: .polkadot),
                minimumAmount: "1100000000000000000"
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "b774c386-5cce-454a-a845-1ec0381538ec",
            xcmAssetId: "b774c386-5cce-454a-a845-1ec0381538ec",
            originSymbol: "XOR",
            originPrecision: 18,
            destinationChainIds: [liberlandChainId],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["Liberland uses 12 decimal places for its representation of XOR."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x0200000000000000000000000000000000000000000000000000000000000000"
                ),
                destinationChainId: liberlandChainId,
                network: .liberland,
                recipient: .liberland,
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "0ef3afdc-cdd3-47cc-bd52-817c54ae65b5",
            xcmAssetId: "0ef3afdc-cdd3-47cc-bd52-817c54ae65b5",
            originSymbol: "LLM",
            originPrecision: 18,
            destinationChainIds: [liberlandChainId],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["Liberland uses 12 decimal places for its representation of LLM."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x00073edd278e1bd6a7f9d0b27d4f3e93b73c8f0832b58a4df13c69611a99f156"
                ),
                destinationChainId: liberlandChainId,
                network: .liberland,
                recipient: .liberland,
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "1c3b4fcb-5a5f-4319-9dce-d178006eb9bf",
            xcmAssetId: "a6b83d39-a488-4b34-8352-280705a792ea",
            originSymbol: "LLD",
            originPrecision: 18,
            destinationChainIds: [liberlandChainId],
            minimumDisplay: "1.1 LLD",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: [
                "Liberland uses 12 decimal places for its representation of LLD.",
                "Locked reviewed identity: the SORA catalog asset ID and Liberland XCM registry ID are different and both must match independently."
            ],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x00513be65493a7fc3e2128d4230061a530acf40478a4affa20bbba27a310673e"
                ),
                destinationChainId: liberlandChainId,
                network: .liberland,
                recipient: .liberland,
                minimumAmount: "1100000000000000000"
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: soraChainId,
            originAssetId: "acc32ee0-8fdc-4743-91e1-f70cc4f3069b",
            xcmAssetId: "acc32ee0-8fdc-4743-91e1-f70cc4f3069b",
            originSymbol: "ASTR",
            originPrecision: 18,
            destinationChainIds: ["9eb76c5184c4ab8679d2d5d819fdf90b9c001403e9e17da2e14b6d8aec4029c6"],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["The destination account must be able to receive ASTR."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .soraBridgeProxyBurn,
                asset: .soraAsset(
                    currencyId: "0x009dd037fcb32f4fe17c513abd4641a2ece844d106e30788124f0c0acc6e748e"
                ),
                destinationChainId: "9eb76c5184c4ab8679d2d5d819fdf90b9c001403e9e17da2e14b6d8aec4029c6",
                network: .polkadot,
                recipient: .parachain(paraId: 2006, accountNetwork: .polkadot),
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: liberlandChainId,
            originAssetId: "30b43eb9-36b4-4b40-bf72-330d2e20ee86",
            xcmAssetId: "30b43eb9-36b4-4b40-bf72-330d2e20ee86",
            originSymbol: "LLM",
            originPrecision: 12,
            destinationChainIds: [soraChainId],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["SORA uses 18 decimal places for its representation of LLM."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .liberlandSoraBridgeAppBurn,
                asset: .liberlandAsset(currencyId: "1"),
                destinationChainId: soraChainId,
                network: .soraMainnet,
                recipient: .sora,
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: liberlandChainId,
            originAssetId: "2e7179c9-4308-420e-a654-43c92d119717",
            xcmAssetId: "2e7179c9-4308-420e-a654-43c92d119717",
            originSymbol: "XOR",
            originPrecision: 12,
            destinationChainIds: [soraChainId],
            minimumDisplay: "Runtime minimum",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: ["SORA uses 18 decimal places for its representation of XOR."],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .liberlandSoraBridgeAppBurn,
                asset: .liberlandAsset(currencyId: "774441749"),
                destinationChainId: soraChainId,
                network: .soraMainnet,
                recipient: .sora,
                minimumAmount: nil
            )
        ),
        ReviewedXcmRouteDefinition(
            originChainId: liberlandChainId,
            originAssetId: "a6b83d39-a488-4b34-8352-280705a792ea",
            xcmAssetId: "a6b83d39-a488-4b34-8352-280705a792e",
            originSymbol: "LLD",
            originPrecision: 12,
            destinationChainIds: [soraChainId],
            minimumDisplay: "1.1 LLD",
            feeDisplay: "Quoted before confirmation",
            estimatedTimeDisplay: "About 2–10 minutes",
            warnings: [
                "SORA uses 18 decimal places for its representation of LLD.",
                "Locked registry warning: the bundled Liberland XCM asset ID does not equal the canonical LLD catalog ID; both exact identities are required."
            ],
            execution: ReviewedCrossChainExecutionDescriptor(
                runtimeCall: .liberlandSoraBridgeAppBurn,
                asset: .liberlandNativeLLD,
                destinationChainId: soraChainId,
                network: .soraMainnet,
                recipient: .sora,
                minimumAmount: "1100000000000"
            )
        )
    ]

    static func definition(for context: ReviewedCrossChainRouteContext) -> ReviewedXcmRouteDefinition? {
        let matches = routes.filter { definition in
            let providerId = definition.originChainId == liberlandChainId ||
                definition.destinationChainIds.contains(liberlandChainId)
                ? "sora-liberland-xcm"
                : "polkaswap-sora-substrate"
            return ReviewedCrossChainRouteContext(
                definition: definition,
                providerId: providerId
            ) == context
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static var soraSubstrateRoutes: [ReviewedXcmRouteDefinition] {
        routes.filter {
            $0.originChainId != liberlandChainId && !$0.destinationChainIds.contains(liberlandChainId)
        }
    }

    static var liberlandRoutes: [ReviewedXcmRouteDefinition] {
        routes.filter {
            $0.originChainId == liberlandChainId || $0.destinationChainIds.contains(liberlandChainId)
        }
    }

    static func validatedOrigin(
        for definition: ReviewedXcmRouteDefinition,
        chainsById: [ChainModel.Id: ChainModel]
    ) -> (ChainAsset, [String])? {
        guard let chain = chainsById[definition.originChainId],
              !chain.isTestnet,
              let xcm = chain.xcm,
              xcm.xcmVersion == .V3 else {
            return nil
        }

        let catalogMatches = chain.chainAssets.filter {
            $0.asset.id == definition.originAssetId &&
                $0.asset.precision == definition.originPrecision &&
                definition.execution.asset.validates($0.asset)
        }
        let runtimeOriginMatches = xcm.availableAssets.filter {
            $0.id == definition.xcmAssetId
        }
        guard catalogMatches.count == 1,
              runtimeOriginMatches.count == 1 else {
            return nil
        }

        let runtimeDestinations = xcm.availableDestinations.filter { destination in
            destination.assets.contains { asset in
                asset.id == definition.xcmAssetId
            }
        }
        guard runtimeDestinations.count == definition.destinationChainIds.count,
              Set(runtimeDestinations.map(\.chainId)) == definition.destinationChainIds else {
            return nil
        }

        let destinationsAreExact = runtimeDestinations.allSatisfy { destination in
            let matchingAssets = destination.assets.filter {
                $0.id == definition.xcmAssetId
            }
            guard matchingAssets.count == 1,
                  let destinationChain = chainsById[destination.chainId] else { return false }
            return definition.execution.validates(
                origin: catalogMatches[0],
                destination: destinationChain
            )
        }
        guard destinationsAreExact else {
            return nil
        }

        let names = definition.destinationChainIds.compactMap { chainsById[$0]?.name }.sorted()
        return (catalogMatches[0], names)
    }
}

private enum ReviewedXcmRouteResolver {
    static func origins(
        providerId: String,
        protocolName: String,
        definitions: [ReviewedXcmRouteDefinition],
        wallet: MetaAccountModel,
        chains: [ChainModel]
    ) -> [CrossChainOriginRoute] {
        let groupedChains = Dictionary(grouping: chains, by: \.chainId)
        guard groupedChains.values.allSatisfy({ $0.count == 1 }) else {
            return []
        }
        let chainsById = groupedChains.mapValues { $0[0] }

        return definitions.compactMap { definition in
            guard let (chainAsset, destinationNames) = ReviewedXcmRouteRegistry.validatedOrigin(
                      for: definition,
                      chainsById: chainsById
                  ),
                  let account = wallet.fetch(for: chainAsset.chain.accountRequest()) else {
                return nil
            }

            let accountId = account.isChainAccount ? account.accountId : nil
            let keyTag = chainAsset.chain.isEthereumBased
                ? KeystoreTagV2.ethereumSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)
                : KeystoreTagV2.substrateSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)
            let canSign = (try? Keychain().checkKey(for: keyTag)) == true

            return CrossChainOriginRoute(
                providerId: providerId,
                chainAsset: chainAsset,
                canSign: canSign,
                unavailableReason: canSign ? nil : NSLocalizedString(
                    "cross_chain.external_signing_unavailable",
                    value: "A local signing key is unavailable. Watch-only and external signing are not supported for this route in this build.",
                    comment: ""
                ),
                protocolName: protocolName,
                destinationNames: destinationNames,
                minimumDisplay: definition.minimumDisplay,
                feeDisplay: definition.feeDisplay,
                estimatedTimeDisplay: definition.estimatedTimeDisplay,
                warnings: definition.warnings,
                reviewedContext: ReviewedCrossChainRouteContext(
                    definition: definition,
                    providerId: providerId
                )
            )
        }
        .sorted {
            ($0.chainAsset.chain.name, $0.chainAsset.asset.symbolUppercased) <
                ($1.chainAsset.chain.name, $1.chainAsset.asset.symbolUppercased)
        }
    }
}

/// Immutable, read-only route authority for directions whose underlying iOS
/// executor cannot yet satisfy the same final identity/balance/fee/minimum
/// guard used by the reviewed SORA burn calls. These definitions are rendered
/// as route rows, but deliberately cannot produce a submission context.
struct WalletXcmRouteProvider: CrossChainRouteProvider {
    let identifier = "wallet-xcm"
    let displayName = "Wallet XCM"
    let unavailableReason = ReviewedWalletXcmRouteCatalog.unavailableReason
    let reviewedUnavailableRoutes = ReviewedWalletXcmRouteCatalog.routes

    func origins(
        wallet _: MetaAccountModel,
        chains _: [ChainModel]
    ) -> [CrossChainOriginRoute] {
        []
    }
}

struct SoraSubstrateBridgeRouteProvider: CrossChainRouteProvider {
    let identifier = "polkaswap-sora-substrate"
    let displayName = "Polkaswap SORA ↔ Substrate"
    let unavailableReason = "No reviewed SORA bridgeProxy.burn route is available for this wallet and current production registry. Add a local SORA account or refresh network metadata."

    func origins(wallet: MetaAccountModel, chains: [ChainModel]) -> [CrossChainOriginRoute] {
        ReviewedXcmRouteResolver.origins(
            providerId: identifier,
            protocolName: "SORA bridge · XCM v3",
            definitions: ReviewedXcmRouteRegistry.soraSubstrateRoutes,
            wallet: wallet,
            chains: chains
        )
    }
}

struct LiberlandXcmRouteProvider: CrossChainRouteProvider {
    let identifier = "sora-liberland-xcm"
    let displayName = "SORA ↔ Liberland"
    let unavailableReason = "No reviewed SORA ↔ Liberland burn route is available for this wallet and current production registry. Add a local account or refresh network metadata."

    func origins(wallet: MetaAccountModel, chains: [ChainModel]) -> [CrossChainOriginRoute] {
        ReviewedXcmRouteResolver.origins(
            providerId: identifier,
            protocolName: "Liberland bridge · XCM v3",
            definitions: ReviewedXcmRouteRegistry.liberlandRoutes,
            wallet: wallet,
            chains: chains
        )
    }
}

struct PolkaswapEvmBridgeRouteProvider: CrossChainRouteProvider {
    let identifier = "polkaswap-sora-evm"
    let displayName = "Polkaswap SORA ↔ EVM"
    let unavailableReason = "The current iOS Polkaswap flow has no reviewed executable SORA ↔ EVM bridge adapter. Quotes and submissions stay disabled until one is approved."
    let reviewedUnavailableRoutes = ReviewedSoraEvmRouteCatalog.routes

    func origins(wallet _: MetaAccountModel, chains _: [ChainModel]) -> [CrossChainOriginRoute] {
        []
    }
}

enum CrossChainProviderRegistry {
    static var defaultProviders: [CrossChainRouteProvider] {
        [
            WalletXcmRouteProvider(),
            SoraSubstrateBridgeRouteProvider(),
            LiberlandXcmRouteProvider(),
            PolkaswapEvmBridgeRouteProvider()
        ]
    }
}
