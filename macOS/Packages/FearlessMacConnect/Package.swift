// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FearlessMacConnect",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SolanaConnect", targets: ["SolanaConnect"]),
               .library(name: "TonConnect", targets: ["TonConnect"])],
    dependencies: [
        .package(path: "../WalletCore"),
        .package(path: "../../../Packages/FearlessWalletConnect"),
        .package(url: "https://github.com/bitmark-inc/tweetnacl-swiftwrap", exact: "1.1.0")
    ],
    targets: [
        .target(name: "SolanaConnect", dependencies: ["WalletCore", "FearlessWalletConnect"]),
        .target(name: "TonConnect", dependencies: ["WalletCore", "FearlessWalletConnect",
            .product(name: "TweetNacl", package: "tweetnacl-swiftwrap")]),
        .testTarget(name: "TonConnectTests", dependencies: ["TonConnect", "FearlessWalletConnect",
            .product(name: "TweetNacl", package: "tweetnacl-swiftwrap")]),
        .testTarget(name: "SolanaConnectTests", dependencies: ["SolanaConnect", "FearlessWalletConnect"])
    ]
)
