import Foundation
import UIKit.UIImage
import SSFModels

struct PurchaseAction {
    let title: String
    let url: URL
    let icon: UIImage
    /// Set when the provider's page asks the user for the receiving address, because the app cannot prefill it.
    var requestedAddress: PurchaseRequestedAddress?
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
