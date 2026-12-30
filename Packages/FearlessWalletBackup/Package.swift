// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FearlessWalletBackup",
    platforms: [.macOS(.v14), .iOS(.v15)],
    products: [.library(name: "FearlessWalletBackup", targets: ["FearlessWalletBackup"])],
    targets: [
        .target(name: "FearlessWalletBackup"),
        .testTarget(name: "FearlessWalletBackupTests", dependencies: ["FearlessWalletBackup"])
    ]
)
