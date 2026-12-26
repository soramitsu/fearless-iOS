import Foundation
import UIKit.UIImage
import SSFModels

enum PurchaseAvailability: Equatable {
    case available
    case unavailable
    case notice(localizationKey: String)
}

struct PurchaseAction {
    let title: String
    let url: URL
    let icon: UIImage
    /// Set when the provider's page asks the user for the receiving address, because the app cannot prefill it.
    var requestedAddress: PurchaseRequestedAddress?
    /// Recheck a provider's restrictions even if the picker or address sheet was already open.
    var availability: () -> PurchaseAvailability = { .available }
}

struct PurchaseRequestedAddress: Equatable {
    let symbol: String
    let address: String
}

protocol PurchaseProviderProtocol {
    func with(appName: String) -> Self
    func with(logoUrl: URL) -> Self
    func with(colorCode: String) -> Self
    func with(callbackUrl: URL) -> Self
    func buildPurchaseActions(asset: AssetModel, address: String) -> [PurchaseAction]
}

extension PurchaseProviderProtocol {
    func with(appName _: String) -> Self {
        self
    }

    func with(logoUrl _: URL) -> Self {
        self
    }

    func with(colorCode _: String) -> Self {
        self
    }

    func with(callbackUrl _: URL) -> Self {
        self
    }
}
