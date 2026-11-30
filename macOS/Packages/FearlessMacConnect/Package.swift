// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FearlessMacConnect",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WebsiteQR", targets: ["WebsiteQR"]),
        .library(name: "SolanaConnect", targets: ["SolanaConnect"]),
        .library(name: "IrohaConnect", targets: ["IrohaConnect"])
    ],
    dependencies: [
        .package(path: "../WalletCore"),
        .package(path: "../../../Native"),
        .package(path: "../../../Packages/FearlessWalletConnect")
    ],
    targets: [
        .target(name: "IrohaConnect", dependencies: ["WalletCore", .product(name: "IrohaCrypto", package: "Native")]),
        .testTarget(name: "IrohaConnectTests", dependencies: ["IrohaConnect"], resources: [.copy("Fixtures")]),
        .target(name: "WebsiteQR"),
        .target(name: "SolanaConnect", dependencies: ["WebsiteQR", "WalletCore", "FearlessWalletConnect"]),
        .testTarget(name: "SolanaConnectTests", dependencies: ["SolanaConnect", "FearlessWalletConnect"])
    ]
)
