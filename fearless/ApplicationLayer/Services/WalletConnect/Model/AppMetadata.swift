import Foundation
import WalletConnectPairing

extension AppMetadata {
    private static let fearlessMetadata: AppMetadata = {
        do {
            let redirect = try AppMetadata.Redirect(native: "fearless://", universal: nil)
            return AppMetadata(
                name: "Fearless wallet",
                description: "Defi wallet",
                url: "https://fearlesswallet.io",
                icons: ["https://raw.githubusercontent.com/soramitsu/shared-features-utils/master/icons/FW%20icon%20128.png"],
                redirect: redirect
            )
        } catch {
            // These static values must satisfy the pinned SDK contract.
            preconditionFailure("Invalid built-in WalletConnect redirect: \(error)")
        }
    }()

    static func createFearlessMetadata() -> AppMetadata {
        fearlessMetadata
    }
}
