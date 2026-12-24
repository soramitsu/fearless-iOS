import XCTest
@testable import fearless
import SSFModels
import UIKit

final class WalletPurchaseProvidersTests: XCTestCase {
    func testMoonPayUrlIsUnsignedAndLeavesTheAddressToTheUser() throws {
        let provider = MoonpayProvider(apiKey: "pk_fixture")
            .with(colorCode: "#FF009A")
            .with(callbackUrl: try XCTUnwrap(URL(string: "fearless://fearless.io/redirect")))

        let url = try XCTUnwrap(provider.buildURLForToken("DOT"))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let names = Set(items.map(\.name))

        XCTAssertEqual(url.host, "buy.moonpay.com")
        XCTAssertEqual(items.first { $0.name == "apiKey" }?.value, "pk_fixture")
        XCTAssertEqual(items.first { $0.name == "currencyCode" }?.value, "dot")
        XCTAssertEqual(items.first { $0.name == "showWalletAddressForm" }?.value, "true")
        XCTAssertTrue(names.contains("redirectURL"))
        // A walletAddress needs a server-made signature; the app must send neither.
        XCTAssertFalse(names.contains("walletAddress"))
        XCTAssertFalse(names.contains("signature"))
    }

    func testMoonPayPurchaseActionIgnoresTheWalletAddress() throws {
        let provider = MoonpayProviderFactory().createProvider(apiKey: "pk_fixture")
        let asset = try JSONDecoder().decode(
            AssetModel.self,
            from: Data(#"{"id":"dot","name":"Polkadot","symbol":"DOT","precision":10}"#.utf8)
        )

        let actions = provider.buildPurchaseActions(asset: asset, address: "15cfSaBcTxNr8rV59cbhdMNCRagFr3GE6B3zZRsCp4QHHKPu")

        XCTAssertEqual(actions.map(\.title), [MoonpayProvider.Constants.title])
        XCTAssertFalse(try XCTUnwrap(actions.first).url.absoluteString.contains("15cfSaBc"))
        XCTAssertEqual(actions.first?.requestedAddress, PurchaseRequestedAddress(
            symbol: "DOT", address: "15cfSaBcTxNr8rV59cbhdMNCRagFr3GE6B3zZRsCp4QHHKPu"
        ))
    }

    /// Presents the address sheet of a DOT purchase in a real window; `host` records what would open after it.
    private func presentAddressSheet(
        address: String, pasteboard: CovHSendPasteboard, host: UIViewController, in root: UIViewController
    ) throws -> SheetAletViewController {
        let asset = try JSONDecoder().decode(
            AssetModel.self,
            from: Data(#"{"id":"dot","name":"Polkadot","symbol":"DOT","precision":10}"#.utf8)
        )
        let action = try XCTUnwrap(MoonpayProvider(apiKey: "").buildPurchaseActions(asset: asset, address: address).first)
        let sheet = try XCTUnwrap(PurchaseViewFactory.createFirstController(
            for: action, host: host, locale: Locale(identifier: "en"), pasteboard: pasteboard
        ) as? SheetAletViewController)
        root.present(sheet, animated: false)
        XCTAssertTrue(CovDFixtures.spin(timeout: 10) { sheet.viewIfLoaded?.window != nil })
        return sheet
    }

    func testCopyAndContinueCopiesTheAddressThenOpensMoonPay() throws {
        let address = "15cfSaBcTxNr8rV59cbhdMNCRagFr3GE6B3zZRsCp4QHHKPu"
        let (root, host, pasteboard) = (UIViewController(), CovHChainAccountWireframeHost(), CovHSendPasteboard())
        pasteboard.string = "an older address"
        let window = try CovDFixtures.host(root)
        defer { CovDFixtures.tearDown(window) }
        let sheet = try presentAddressSheet(address: address, pasteboard: pasteboard, host: host, in: root)
        XCTAssertEqual(pasteboard.string, "an older address", "nothing is copied before the button is pressed")

        let actions = try XCTUnwrap(CovHChainAccountSheetReader.model(of: sheet)).actions
        XCTAssertEqual(actions.map(\.title), ["Copy address and continue"])
        actions.first?.button.sendActions(for: .touchUpInside)

        XCTAssertTrue(CovDFixtures.spin(timeout: 10) { !host.presented.isEmpty })
        XCTAssertEqual(pasteboard.string, address)
        XCTAssertEqual(host.presented.count, 1)
        XCTAssertTrue(host.presented.first is PurchaseViewController)
        XCTAssertNil(root.presentedViewController)
    }

    func testClosingTheAddressSheetCopiesNothingAndOpensNothing() throws {
        let (root, host, pasteboard) = (UIViewController(), CovHChainAccountWireframeHost(), CovHSendPasteboard())
        pasteboard.string = "an older address"
        let window = try CovDFixtures.host(root)
        defer { CovDFixtures.tearDown(window) }
        let sheet = try presentAddressSheet(address: "15cfSaBc", pasteboard: pasteboard, host: host, in: root)

        sheet.rootView.closeButton.sendActions(for: .touchUpInside)

        XCTAssertTrue(CovDFixtures.spin(timeout: 10) { root.presentedViewController == nil })
        XCTAssertEqual(pasteboard.string, "an older address")
        XCTAssertTrue(host.presented.isEmpty)
    }

    func testMoonPayOpensWithoutAPartnerKey() throws {
        let url = try XCTUnwrap(MoonpayProvider(apiKey: "").buildURLForToken("dot"))
        XCTAssertEqual(url.absoluteString, "https://buy.moonpay.com/?currencyCode=dot&showWalletAddressForm=true")
    }

    /// The live list gives DOT ["moonpay", "ramp", "coinbase"]; "coinbase" used to void all three.
    func testAProviderThisBuildDoesNotKnowKeepsTheOthers() throws {
        func providers(_ list: String) throws -> [PurchaseProvider]? {
            try JSONDecoder().decode(AssetModel.self, from: Data(
                #"{"id":"dot","name":"Polkadot","symbol":"dot","precision":10,"purchaseProviders":\#(list)}"#.utf8
            )).purchaseProviders
        }
        XCTAssertEqual(try providers(#"["moonpay","ramp","coinbase"]"#), [.moonpay, .ramp])
        XCTAssertEqual(try providers(#"["coinbase"]"#), [])
        XCTAssertNil(try providers("null"))
    }
}
