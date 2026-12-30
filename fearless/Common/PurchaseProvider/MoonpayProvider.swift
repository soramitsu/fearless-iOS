import Foundation
import SSFModels

/// Opens MoonPay's hosted widget with an unsigned URL. Supplying `walletAddress` requires a
/// signature made with MoonPay's secret key, which belongs on a server, so the wallet leaves the
/// address for the user to enter in MoonPay (`showWalletAddressForm`), as the Android app does.
/// The widget also opens without a partner key, so a build that has none leaves `apiKey` out.
final class MoonpayProvider: PurchaseProviderProtocol {
    enum Constants {
        static let title = "Moonpay"
        static let icon = R.image.iconMoonPay()
        // MoonPay's 23 December notice gives a date only. Use 8 January 2027, 00:00 UTC.
        static let eeaBuyCutoff = Date(timeIntervalSince1970: 1_799_366_400)
        static let eeaCountries: Set<String> = [
            "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR",
            "DE", "GR", "HU", "IS", "IE", "IT", "LV", "LI", "LT", "LU",
            "MT", "NL", "NO", "PL", "PT", "RO", "SK", "SI", "ES", "SE"
        ]
    }

    static let baseUrlString = "https://buy.moonpay.com/"

    private var colorCode: String?
    private var callbackUrl: URL?

    let apiKey: String
    private let trustedCountryCode: () -> String?
    private let now: () -> Date

    // The wallet has no verified customer country. Never substitute language or device locale.
    init(
        apiKey: String,
        trustedCountryCode: @escaping () -> String? = { nil },
        now: @escaping () -> Date = Date.init
    ) {
        self.apiKey = apiKey
        self.trustedCountryCode = trustedCountryCode
        self.now = now
    }

    private func availability(for token: String) -> PurchaseAvailability {
        let symbol = token.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard symbol == "USDT" || symbol == "PYUSD", now() >= Constants.eeaBuyCutoff else {
            return .available
        }
        guard let country = trustedCountryCode()?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              country.count == 2 else {
            return .notice(localizationKey: "purchase.moonpay.eea")
        }
        return Constants.eeaCountries.contains(country) ? .unavailable : .available
    }

    func with(colorCode: String) -> Self {
        self.colorCode = colorCode
        return self
    }

    func with(callbackUrl: URL) -> Self {
        self.callbackUrl = callbackUrl
        return self
    }

    func buildPurchaseActions(asset: AssetModel, address: String) -> [PurchaseAction] {
        if let url = buildURLForToken(asset.symbol) {
            return [PurchaseAction(
                title: Constants.title,
                url: url,
                icon: Constants.icon!,
                requestedAddress: PurchaseRequestedAddress(symbol: asset.symbolUppercased, address: address),
                availability: { [symbol = asset.symbol] in self.availability(for: symbol) }
            )]
        }
        return []
    }

    func buildURLForToken(_ token: String) -> URL? {
        guard availability(for: token) != .unavailable,
              var components = URLComponents(string: Self.baseUrlString) else { return nil }

        var percentEncodedQueryItems = [
            URLQueryItem(name: "currencyCode", value: token.lowercased()),
            URLQueryItem(name: "showWalletAddressForm", value: "true")
        ]

        if !apiKey.isEmpty {
            percentEncodedQueryItems.insert(URLQueryItem(name: "apiKey", value: apiKey), at: 0)
        }

        if let colorCode = colorCode {
            let percentEncodedValue = colorCode.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            percentEncodedQueryItems.append(URLQueryItem(name: "colorCode", value: percentEncodedValue))
        }

        if let callbackUrl = callbackUrl?.absoluteString {
            let percentEncodedValue = callbackUrl.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed)
            percentEncodedQueryItems.append(URLQueryItem(name: "redirectURL", value: percentEncodedValue))
        }

        components.percentEncodedQueryItems = percentEncodedQueryItems

        return components.url
    }
}
