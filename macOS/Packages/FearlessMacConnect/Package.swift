// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FearlessMacConnect",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TonConnect", targets: ["TonConnect"]),
        .library(name: "WebsiteQR", targets: ["WebsiteQR"]),
        .library(name: "SolanaConnect", targets: ["SolanaConnect"]),
        .library(name: "IrohaConnect", targets: ["IrohaConnect"])
    ],
    dependencies: [
        .package(path: "../WalletCore"),
        .package(url: "https://github.com/attaswift/BigInt.git", exact: "5.3.0"),
        .package(path: "../../../Native"),
        .package(url: "https://github.com/bitmark-inc/tweetnacl-swiftwrap", exact: "1.1.0"),
        .package(path: "../../../Packages/FearlessWalletConnect")
    ],
    targets: [
        .target(name: "IrohaConnect", dependencies: ["WalletCore", .product(name: "IrohaCrypto", package: "Native")]),
        .testTarget(name: "IrohaConnectTests", dependencies: ["IrohaConnect"], resources: [.copy("Fixtures")]),
        .target(name: "TonConnect", dependencies: ["WalletCore", "FearlessWalletConnect",
            .product(name: "TweetNacl", package: "tweetnacl-swiftwrap")]),
        .testTarget(name: "TonConnectTests", dependencies: ["TonConnect", "WebsiteQR", "FearlessWalletConnect",
            .product(name: "TweetNacl", package: "tweetnacl-swiftwrap")], resources: [.copy("Fixtures")]),
        .target(name: "WebsiteQR"),
        .target(name: "SolanaConnect", dependencies: ["WebsiteQR", "WalletCore", "FearlessWalletConnect", "BigInt"]),
        .testTarget(name: "SolanaConnectTests", dependencies: ["SolanaConnect", "FearlessWalletConnect"], resources: [.copy("Fixtures")])
    ]
)
