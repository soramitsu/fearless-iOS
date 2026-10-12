import XCTest
import UIKit
import SSFModels
@testable import fearless

final class WalletSendConfirmNetworkRowTests: XCTestCase {
    func testFactoryNamesActualNetworkAndTokenStandard() throws {
        let assets = try SendNetworkFixture.assets()
        let erc20 = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        XCTAssertEqual(WalletSendConfirmViewModelFactory.networkName(chain: erc20.chain, asset: erc20.asset), "Ethereum · ERC-20")
        for id in [UniversalWalletRegistry.bitcoinMainnet.chainId, UniversalWalletRegistry.solanaMainnet.chainId] {
            let asset = try XCTUnwrap(assets.first { $0.chain.chainId == id })
            let factory = WalletSendConfirmViewModelFactory(amountFormatterFactory: AssetBalanceFormatterFactory(), assetInfo: asset.asset.displayInfo(with: asset.chain.icon))
            let model = factory.buildViewModel(parameters: WalletSendConfirmViewModelFactoryParameters(
                amount: 1, senderAccountViewModel: nil, receiverAccountViewModel: nil, assetBalanceViewModel: nil,
                tipRequired: false, tipViewModel: nil, feeViewModel: nil, wallet: AccountGenerator.generateMetaAccount(),
                locale: Locale(identifier: "en"), scamInfo: nil, assetModel: asset.asset, chain: asset.chain
            ))
            XCTAssertEqual(model.networkName, asset.chain.name)
            XCTAssertFalse(model.networkIsTestnet)
        }
    }

    @MainActor
    func testNetworkIsFirstDetailAndTestnetWarningIsAlwaysReadable() throws {
        let layout = WalletSendConfirmViewLayout()
        XCTAssertTrue(layout.infoViewsStackView.arrangedSubviews.first === layout.networkView)
        layout.networkView.bind(name: "Taira", isTestnet: true, icon: nil, locale: Locale(identifier: "en"))
        XCTAssertEqual(layout.networkView.titleLabel.text, "NETWORK")
        XCTAssertFalse(layout.networkView.testnetLabel.isHidden)
        XCTAssertTrue(layout.networkView.accessibilityLabel?.contains("Test tokens have no value") == true)
        layout.networkView.bind(name: "Bitcoin", isTestnet: false, icon: nil, locale: Locale(identifier: "en"))
        XCTAssertTrue(layout.networkView.testnetLabel.isHidden)
        XCTAssertFalse(layout.networkView.accessibilityLabel?.contains("Test tokens") == true)
    }

    @MainActor
    func testLongNetworkWrapsOnSmallScreenAtLargestTextSize() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        let parent = UIViewController()
        let child = UIViewController()
        let layout = WalletSendConfirmViewLayout()
        child.view = layout
        parent.addChild(child)
        parent.view.addSubview(layout)
        layout.frame = parent.view.bounds
        layout.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        child.didMove(toParent: parent)
        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge), forChild: child)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let name = "Very long network name that must remain fully visible · ERC-20"
        layout.networkView.bind(name: name, isTestnet: true, icon: nil, locale: Locale(identifier: "en"))
        window.layoutIfNeeded()
        layout.layoutIfNeeded()
        layout.contentView.layoutIfNeeded()
        layout.networkView.layoutIfNeeded()
        let label = layout.networkView.nameLabel
        XCTAssertEqual(label.numberOfLines, 0)
        XCTAssertGreaterThan(label.bounds.height, label.font.lineHeight * 1.8)
        XCTAssertGreaterThan(label.bounds.width, 100)
        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height)
        XCTAssertTrue(layout.networkView.accessibilityLabel?.contains(name) == true)
        XCTAssertLessThanOrEqual(layout.contentView.frame.maxY, layout.confirmButton.frame.minY)
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: layout.bounds).image { _ in
            layout.drawHierarchy(in: layout.bounds, afterScreenUpdates: true)
        })
        attachment.name = "send-network-first-small-largest-text"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
