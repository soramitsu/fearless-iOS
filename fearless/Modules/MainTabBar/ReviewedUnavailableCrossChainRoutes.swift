import UIKit
import SoraKeystore
import SSFModels

struct ReviewedUnavailableCrossChainRouteDefinition: Equatable {
    let id: String
    let providerId: String
    let originNetworkName: String
    let originChainId: ChainModel.Id
    let originEcosystem: String
    let destinationNetworkName: String
    let destinationChainId: ChainModel.Id
    let destinationEcosystem: String
    let originCatalogAssetId: AssetModel.Id
    let originCanonicalAssetId: AssetModel.Id
    let originRouteAssetId: AssetModel.Id
    let destinationCatalogAssetId: AssetModel.Id?
    let destinationRouteAssetId: AssetModel.Id
    let symbol: String
    let precision: UInt16
    let minimumAmount: String?
    let protocolName: String
    let feeDisplay: String
    let estimatedTimeDisplay: String
    let warnings: [String]
    let unavailableReason: String

    var assetKey: AssetKey {
        AssetKey(
            ecosystem: originEcosystem,
            chainId: originChainId,
            assetId: originCanonicalAssetId
        )
    }

    var minimumDisplay: String {
        minimumAmount.map { "\($0) \(symbol)" } ?? "No fixed minimum; live runtime state required"
    }

    /// Read-only catalog entries cannot be promoted into the transfer flow.
    var isExecutable: Bool {
        false
    }
}

enum ReviewedWalletXcmRouteCatalog {
    static let unavailableReason = "Unavailable on iOS: SSFXCM discovers routes, assets and fees by symbol. "
        + "It cannot bind this exact AssetKey, pallet call, live balances, fees, minimum and remote kill switch "
        + "into one adjacent final submission guard."

    private enum Chain {
        static let polkadot = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
        static let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"
        static let polkadotAssetHub = "68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f"
        static let kusamaAssetHub = "48239ef607d7928874027a43a67689209727dfb3d3dc5e5b03a39bdc2eda771a"
        static let moonbeam = "fe58ea77779b7abda7da4ec526d14db9b1e9cd40a217c34892af80a9b332b76d"
        static let moonriver = "401a1f9dca3da46f5c4091016c8a2f26dcea05865116b286f60f668207d1474b"
        static let acala = "fc41b9bd8ef8fe53d58c7ea67c794c7ec9a73daf05e6d54b14ff6342c99ba64c"
        static let karura = "baf5aabe40646d11f0ee8abbdc64f4a4b7674925cba08e4a05ff9ebed6e2126b"
        static let parallel = "e61a41c53f5dcd0beb09df93b34402aada44cb05117b71059cce40a2723a4e97"
        static let bifrost = "9f28c6a68e0fc9646eff64935684f6eeeece527e37bbe1f213d22caa1d9d6bed"
    }

    private static let dotXcmAssetId = "99e66d4f-00cd-4d73-bd1b-3adadcacffb2"
    private static let ksmXcmAssetId = "0ceffe96-8090-404e-815c-91118ee5dd65"

    static let routes: [ReviewedUnavailableCrossChainRouteDefinition] = [
        walletRoute(
            origin: ("Polkadot", Chain.polkadot, "substrate"),
            destination: ("Polkadot Asset Hub", Chain.polkadotAssetHub, "substrate"),
            catalogAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            canonicalAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Polkadot", Chain.polkadot, "substrate"),
            destination: ("Moonbeam", Chain.moonbeam, "evm"),
            catalogAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            canonicalAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Polkadot", Chain.polkadot, "substrate"),
            destination: ("Acala", Chain.acala, "substrate"),
            catalogAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            canonicalAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Polkadot", Chain.polkadot, "substrate"),
            destination: ("Parallel", Chain.parallel, "substrate"),
            catalogAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            canonicalAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Kusama", Chain.kusama, "substrate"),
            destination: ("Kusama Asset Hub", Chain.kusamaAssetHub, "substrate"),
            catalogAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            canonicalAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Kusama", Chain.kusama, "substrate"),
            destination: ("Moonriver", Chain.moonriver, "evm"),
            catalogAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            canonicalAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Kusama", Chain.kusama, "substrate"),
            destination: ("Karura", Chain.karura, "substrate"),
            catalogAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            canonicalAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Polkadot Asset Hub", Chain.polkadotAssetHub, "substrate"),
            destination: ("Polkadot", Chain.polkadot, "substrate"),
            catalogAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            canonicalAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Acala", Chain.acala, "substrate"),
            destination: ("Polkadot", Chain.polkadot, "substrate"),
            catalogAssetId: "ed98bee1-34ce-4aa2-896e-508380dea1c2",
            canonicalAssetId: "ed98bee1-34ce-4aa2-896e-508380dea1c2",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Parallel", Chain.parallel, "substrate"),
            destination: ("Polkadot", Chain.polkadot, "substrate"),
            catalogAssetId: "769ffb89-fd2f-4add-94a1-d2f9f716c143",
            canonicalAssetId: "101",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Moonbeam", Chain.moonbeam, "evm"),
            destination: ("Polkadot", Chain.polkadot, "substrate"),
            catalogAssetId: "7e4e064e-2b23-4eb5-96db-e6491c4031e5",
            canonicalAssetId: "42259045809535163221576417993425387648",
            symbol: "DOT",
            precision: 10
        ),
        walletRoute(
            origin: ("Kusama Asset Hub", Chain.kusamaAssetHub, "substrate"),
            destination: ("Kusama", Chain.kusama, "substrate"),
            catalogAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            canonicalAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Karura", Chain.karura, "substrate"),
            destination: ("Kusama", Chain.kusama, "substrate"),
            catalogAssetId: "223b0282-b5c9-48ed-87e3-5e9ef6714ac8",
            canonicalAssetId: "223b0282-b5c9-48ed-87e3-5e9ef6714ac8",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Moonriver", Chain.moonriver, "evm"),
            destination: ("Kusama", Chain.kusama, "substrate"),
            catalogAssetId: "980af72c-d1b8-46c7-9793-fa87912652ec",
            canonicalAssetId: "42259045809535163221576417993425387648",
            symbol: "KSM",
            precision: 12
        ),
        walletRoute(
            origin: ("Bifrost Kusama", Chain.bifrost, "substrate"),
            destination: ("Kusama", Chain.kusama, "substrate"),
            catalogAssetId: "922c191c-4cb8-407e-8b81-2cfc52170c3b",
            canonicalAssetId: "922c191c-4cb8-407e-8b81-2cfc52170c3b",
            symbol: "KSM",
            precision: 12
        )
    ]

    private static func walletRoute(
        origin: (name: String, chainId: ChainModel.Id, ecosystem: String),
        destination: (name: String, chainId: ChainModel.Id, ecosystem: String),
        catalogAssetId: AssetModel.Id,
        canonicalAssetId: AssetModel.Id,
        symbol: String,
        precision: UInt16
    ) -> ReviewedUnavailableCrossChainRouteDefinition {
        let routeAssetId = symbol == "DOT" ? dotXcmAssetId : ksmXcmAssetId
        return ReviewedUnavailableCrossChainRouteDefinition(
            id: [
                "unavailable-v1",
                "wallet-xcm",
                origin.chainId,
                destination.chainId,
                catalogAssetId
            ].joined(separator: ":"),
            providerId: "wallet-xcm",
            originNetworkName: origin.name,
            originChainId: origin.chainId,
            originEcosystem: origin.ecosystem,
            destinationNetworkName: destination.name,
            destinationChainId: destination.chainId,
            destinationEcosystem: destination.ecosystem,
            originCatalogAssetId: catalogAssetId,
            originCanonicalAssetId: canonicalAssetId,
            originRouteAssetId: routeAssetId,
            destinationCatalogAssetId: nil,
            destinationRouteAssetId: routeAssetId,
            symbol: symbol,
            precision: precision,
            minimumAmount: nil,
            protocolName: "Polkadot XCM v3",
            feeDisplay: "Live origin and destination fees unavailable while execution is blocked",
            estimatedTimeDisplay: "About 2–10 minutes when reviewed execution is enabled",
            warnings: [
                "Catalog, canonical AssetKey and XCM identities must each match exactly.",
                "No funds are submitted while this route remains unavailable."
            ],
            unavailableReason: unavailableReason
        )
    }
}

enum ReviewedSoraEvmRouteCatalog {
    static let routes: [ReviewedUnavailableCrossChainRouteDefinition] = [
        ReviewedUnavailableCrossChainRouteDefinition(
            id: "unavailable-v1:polkaswap-sora-evm:7e4e32d0feafd4f9c9414b0be86373f9a1efa904809b683453a9af6856d38ad5:1:82f45df3-b6d8-43e7-a440-c0e73ab59785",
            providerId: "polkaswap-sora-evm",
            originNetworkName: "SORA Mainnet",
            originChainId: ReviewedXcmRouteRegistry.soraChainId,
            originEcosystem: "substrate",
            destinationNetworkName: "Ethereum Mainnet",
            destinationChainId: "1",
            destinationEcosystem: "evm",
            originCatalogAssetId: "82f45df3-b6d8-43e7-a440-c0e73ab59785",
            originCanonicalAssetId: "0x0200070000000000000000000000000000000000000000000000000000000000",
            originRouteAssetId: "82f45df3-b6d8-43e7-a440-c0e73ab59785",
            destinationCatalogAssetId: "c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            destinationRouteAssetId: "c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            symbol: "ETH",
            precision: 18,
            minimumAmount: nil,
            protocolName: "SORA ↔ Ethereum legacy bridge",
            feeDisplay: "Multi-step fees cannot be quoted safely in this release",
            estimatedTimeDisplay: "About 10–60 minutes plus claim",
            warnings: ["No funds are submitted while this capability is unavailable."],
            unavailableReason: "Ethereum delivery requires a second claim transaction and recovery tracking. This route stays unavailable until that full flow is reviewed."
        ),
        ReviewedUnavailableCrossChainRouteDefinition(
            id: "unavailable-v1:polkaswap-sora-evm:1:7e4e32d0feafd4f9c9414b0be86373f9a1efa904809b683453a9af6856d38ad5:c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            providerId: "polkaswap-sora-evm",
            originNetworkName: "Ethereum Mainnet",
            originChainId: "1",
            originEcosystem: "evm",
            destinationNetworkName: "SORA Mainnet",
            destinationChainId: ReviewedXcmRouteRegistry.soraChainId,
            destinationEcosystem: "substrate",
            originCatalogAssetId: "c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            originCanonicalAssetId: "c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            originRouteAssetId: "c2a6c062-d511-4bde-9ce6-ea775d2a302c",
            destinationCatalogAssetId: "82f45df3-b6d8-43e7-a440-c0e73ab59785",
            destinationRouteAssetId: "82f45df3-b6d8-43e7-a440-c0e73ab59785",
            symbol: "ETH",
            precision: 18,
            minimumAmount: nil,
            protocolName: "SORA ↔ Ethereum legacy bridge",
            feeDisplay: "Multi-step gas, allowance and bridge fees cannot be quoted safely in this release",
            estimatedTimeDisplay: "About 10–60 minutes plus claim",
            warnings: ["No funds are submitted while this capability is unavailable."],
            unavailableReason: "Ethereum → SORA requires a contract transaction, live gas and allowance checks, and recovery tracking. This route stays unavailable until that full flow is reviewed."
        )
    ]
}

enum ReviewedUnavailableCrossChainRouteCatalog {
    static let routes = ReviewedWalletXcmRouteCatalog.routes + ReviewedSoraEvmRouteCatalog.routes
}
