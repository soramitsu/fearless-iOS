// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FearlessMacConnect",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SolanaConnect", targets: ["SolanaConnect"])],
    dependencies: [
        .package(path: "../WalletCore"),
        .package(path: "../../../Packages/FearlessWalletConnect")
    ],
    targets: [
        .target(name: "SolanaConnect", dependencies: ["WalletCore", "FearlessWalletConnect"]),
        .testTarget(name: "SolanaConnectTests", dependencies: ["SolanaConnect", "FearlessWalletConnect"])
    ]
)
