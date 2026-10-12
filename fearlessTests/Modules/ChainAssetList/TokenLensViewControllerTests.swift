import XCTest
import UIKit
import SSFModels
import SoraFoundation
@testable import fearless

final class TokenLensViewControllerTests: XCTestCase {
    @MainActor
    func testSingletonStaysFlatAndKeepsNetworkAndTrustLabel() throws {
        let (model, _) = try fixture(single: true)
        let output = TokenLensOutputSpy()
        let controller = ChainAssetListViewController(bannersViewController: nil, output: output, keyboardAdoptable: false, localizationManager: LocalizationManager.shared)
        let window = try host(controller)
        defer { window.isHidden = true }
        controller.didReceive(viewModel: model)
        let table = controller.rootView.tableView
        let cell = try XCTUnwrap(controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0)) as? ChainAccountBalanceTableCell)
        XCTAssertEqual(cell.cloudViewEdgeInsets.left, UIConstants.bigOffset)
        var pending: [UIView] = [cell]
        var labels: [String] = []
        while let next = pending.popLast() {
            if let label = next as? UILabel, let text = label.text { labels.append(text) }
            pending += next.subviews
        }
        let member = try XCTUnwrap(model.tokenRows.first?.model.children.first)
        XCTAssertTrue(labels.contains { $0.contains(member.networkName) && $0.contains("VERIFIED") })
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(output.selectedAssets, [member.chainAsset.assetKey])
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
    }

    @MainActor
    func testPartialAndUnavailableGroupPricesRemainExplicit() throws {
        let (model, _) = try fixture()
        let original = try XCTUnwrap(model.tokenRows.first)
        let partial = TokenGroupRowModel(id: original.model.id, symbol: original.model.symbol, name: original.model.name, icon: nil, amount: 2, fiat: 1, unpricedNetworkCount: 1, children: original.model.children, zeroChildren: original.model.zeroChildren, isSingleNetwork: false)
        let cell = TokenGroupBalanceTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(TokenGroupRowViewModel(model: partial, amountText: "2 USDT", fiatText: "$1.00"), expanded: false, locale: Locale(identifier: "en"))
        XCTAssertEqual(cell.pricingLabel.text, "1 networks without a price")
        XCTAssertFalse(cell.pricingLabel.isHidden)
        cell.bind(TokenGroupRowViewModel(model: partial, amountText: "2 USDT", fiatText: nil), expanded: false, locale: Locale(identifier: "en"))
        XCTAssertEqual(cell.fiatLabel.text, "Price unavailable")
        XCTAssertTrue(cell.pricingLabel.isHidden)
    }

    @MainActor
    func testExpandInsertsExactChildRowsAndKeepsZeroNetworksCollapsed() throws {
        let (model, _) = try fixture()
        let output = TokenLensOutputSpy()
        let controller = ChainAssetListViewController(bannersViewController: nil, output: output, keyboardAdoptable: false, localizationManager: LocalizationManager.shared)
        let window = try host(controller)
        defer { window.isHidden = true }
        controller.didReceive(viewModel: model)
        let table = controller.rootView.tableView
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 4)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(output.selectedAssets, [model.tokenRows[0].model.children[0].chainAsset.assetKey])
        controller.tableView(table, didSelectRowAt: IndexPath(row: 3, section: 0))
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 5)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 4, section: 0))
        XCTAssertEqual(output.selectedAssets.last, model.tokenRows[0].model.zeroChildren[0].chainAsset.assetKey)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
    }

    @MainActor
    func testLensAndExpansionPersistPerWalletAndStaleCellActionsAreRejected() throws {
        let suite = "token-lens-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PortfolioCollapseStore(userDefaults: defaults)
        let (model, _) = try fixture()
        let output = TokenLensOutputSpy()
        let controller = ChainAssetListViewController(bannersViewController: nil, output: output, keyboardAdoptable: false, localizationManager: LocalizationManager.shared, collapseStore: store)
        let window = try host(controller)
        defer { window.isHidden = true }
        controller.didReceive(viewModel: model)
        let table = controller.rootView.tableView
        let oldCell = try XCTUnwrap(controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0)) as? TokenGroupBalanceTableCell)
        let oldAction = oldCell.onAction
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(store.identifiers(walletId: try XCTUnwrap(model.walletId), kind: "token"), [model.tokenRows[0].model.id])
        controller.rootView.lensControl.selectedSegmentIndex = 1
        controller.rootView.lensControl.sendActions(for: .valueChanged)
        XCTAssertEqual(output.lenses, [.network])
        XCTAssertEqual(store.lens(walletId: try XCTUnwrap(model.walletId)), .network)
        var other = model
        other.walletId = "other-wallet"
        controller.didReceive(viewModel: other)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(store.lens(walletId: "other-wallet"), .token)
        controller.didReceive(viewModel: model)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 4)
        oldAction?(.receive)
        XCTAssertTrue(output.groupActions.isEmpty, "A→B→A must not revive an old cell's action")
    }

    @MainActor
    func testGroupAccessibilityExposesActionsAndPartialPricing() throws {
        let (model, _) = try fixture()
        let row = try XCTUnwrap(model.tokenRows.first)
        let cell = TokenGroupBalanceTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(row, expanded: false, locale: Locale(identifier: "en"))
        XCTAssertEqual(cell.accessibilityCustomActions?.map(\.name), ["Expand", "Send", "Receive", "Hide"])
        XCTAssertTrue(cell.accessibilityLabel?.contains("3 networks") == true)
        XCTAssertEqual(cell.accessibilityValue, "Collapsed")
        var activated = 0
        var received: SwipableCellButtonType?
        cell.onActivate = { activated += 1 }
        cell.onAction = { received = $0 }
        XCTAssertTrue(cell.accessibilityActivate())
        XCTAssertEqual(activated, 1)
        let receive = try XCTUnwrap(cell.accessibilityCustomActions?.first { $0.name == "Receive" })
        XCTAssertTrue(receive.actionHandler?(receive) == true)
        XCTAssertEqual(received, .receive)
        cell.prepareForReuse()
        XCTAssertFalse(cell.accessibilityActivate())
        XCTAssertNil(cell.accessibilityCustomActions)
    }

    @MainActor
    func testTokenCellLargeTextFitsOnSmallScreen() throws {
        let (model, _) = try fixture()
        let controller = ChainAssetListViewController(bannersViewController: nil, output: TokenLensOutputSpy(), keyboardAdoptable: false, localizationManager: LocalizationManager.shared)
        let parent = UIViewController()
        parent.addChild(controller)
        parent.view.addSubview(controller.view)
        controller.view.frame = parent.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.didMove(toParent: parent)
        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge), forChild: controller)
        let window = try host(parent)
        defer { window.isHidden = true }
        controller.didReceive(viewModel: model)
        window.layoutIfNeeded()
        let cell = try XCTUnwrap(controller.rootView.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? TokenGroupBalanceTableCell)
        for label in [cell.symbolLabel, cell.networksLabel, cell.amountLabel, cell.fiatLabel, cell.pricingLabel] where !label.isHidden {
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height)
        }
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image)
        attachment.name = "token-lens-small-largest-text"
        attachment.lifetime = .keepAlways
        add(attachment)
        let table = controller.rootView.tableView
        let footer = try XCTUnwrap(table.tableFooterView)
        table.scrollRectToVisible(footer.frame, animated: false)
        window.layoutIfNeeded()
        var pending: [UIView] = [footer]
        while let next = pending.popLast() {
            if let label = next as? UILabel, !label.isHidden, label.text?.isEmpty == false {
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height, label.text ?? "")
            }
            pending += next.subviews
        }
        XCTAssertFalse(controller.rootView.footerButton.imageWithTitleView?.title?.isEmpty ?? true)
        let button = controller.rootView.footerButton
        let background = try XCTUnwrap(button.triangularedView)
        let shape = try XCTUnwrap(background.layer as? CAShapeLayer)
        let content = try XCTUnwrap(button.imageWithTitleView)
        XCTAssertEqual(background.fillColor.cgColor.alpha, 0.08, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(shape.fillColor).alpha, 0.08, accuracy: 0.001)
        XCTAssertGreaterThan(content.bounds.width, 20)
        XCTAssertGreaterThan(content.bounds.height, 10)
        XCTAssertTrue(button.bounds.intersects(content.frame))
        let metrics = XCTAttachment(string: "Button: \(button.frame), content: \(content.frame), title: \(content.title ?? ""), fill alpha: \(background.fillColor.cgColor.alpha), shape alpha: \(shape.fillColor?.alpha ?? -1)")
        metrics.name = "token-footer-render-metrics"
        metrics.lifetime = .keepAlways
        add(metrics)
        // drawHierarchy can capture the previous rasterized layer immediately
        // after this synchronous test adds and scrolls a shape-backed control.
        // Let UIKit complete a display pass before accepting the visible result.
        let displayed = expectation(description: "footer display settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { displayed.fulfill() }
        wait(for: [displayed], timeout: 2)
        let footerAttachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        })
        footerAttachment.name = "token-lens-footer-small-largest-text"
        footerAttachment.lifetime = .keepAlways
        add(footerAttachment)
        var renderViews: [UIView] = [button]
        var renderMetrics: [String] = []
        while let item = renderViews.popLast() {
            renderMetrics.append("\(type(of: item)): frame=\(item.frame) hidden=\(item.isHidden) alpha=\(item.alpha) opaque=\(item.isOpaque) label=\((item as? UILabel)?.text ?? "")")
            renderViews += item.subviews
        }
        let renderDiagnostic = XCTAttachment(string: renderMetrics.joined(separator: "\n"))
        renderDiagnostic.name = "token-footer-view-diagnostics"
        renderDiagnostic.lifetime = .keepAlways
        add(renderDiagnostic)
        let layerImage = XCTAttachment(image: UIGraphicsImageRenderer(bounds: button.bounds).image { context in
            button.layer.render(in: context.cgContext)
        })
        layerImage.name = "token-footer-layer-diagnostic"
        layerImage.lifetime = .keepAlways
        add(layerImage)
        background.isOpaque = false
        background.layer.shouldRasterize = false
        let withoutRasterization = XCTAttachment(image: UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        })
        withoutRasterization.name = "token-footer-without-rasterization-diagnostic"
        withoutRasterization.lifetime = .keepAlways
        add(withoutRasterization)
    }

    func testPortfolioStringsResolveEveryShippedLocale() {
        let keys = ["lens.tokens", "lens.networks", "network_count", "price_unavailable", "partial_value", "custom_order", "popular_tokens", "zero_tokens", "expand", "collapse", "hide_group", "choose_network"]
        for language in ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"] {
            for suffix in keys {
                let key = "portfolio." + suffix
                let value = PortfolioStrings.text(key, locale: Locale(identifier: language))
                XCTAssertNotEqual(value, key, "\(language): \(key)")
                XCTAssertFalse(value.isEmpty)
            }
        }
        XCTAssertEqual(PortfolioStrings.text("portfolio.lens.networks", locale: Locale(identifier: "ja")), "ネットワーク")
        XCTAssertEqual(PortfolioStrings.text("ux.collapsed", locale: Locale(identifier: "pt-PT")), "Recolhido")
        XCTAssertEqual(PortfolioStrings.text("ux.expanded", locale: Locale(identifier: "pt-PT")), "Expandido")
    }

    private func fixture(single: Bool = false) throws -> (ChainAssetListViewModel, MetaAccountModel) {
        var assets = try SendNetworkFixture.assets().filter { CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == "usdt" }.sorted { $0.chain.name < $1.chain.name }
        XCTAssertEqual(assets.count, 3)
        if single { assets = Array(assets.prefix(1)) }
        let wallet = AccountGenerator.generateMetaAccount()
        var infos: [ChainAssetKey: AccountInfo?] = [:]
        for asset in assets.prefix(2) {
            let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
            infos[asset.uniqueKey(accountId: account.accountId)] = AccountInfo(nonce: 0, consumers: 0, providers: 0, data: AccountData(free: 1_000_000, reserved: 0, frozen: 0, flags: 0))
        }
        let factory = ChainAssetListViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())
        return (factory.buildViewModel(wallet: wallet, chainAssets: assets, locale: Locale(identifier: "en"), accountInfos: infos, chainsWithIssue: [], shouldRunManageAssetAnimate: false, displayType: .assetChains, chainSettings: [], networkFilter: nil, search: nil), wallet)
    }

    @MainActor
    private func host(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    @MainActor
    func testGeneratedDesignColorsExistInApplicationBundleForEveryAppearance() throws {
        XCTAssertEqual(FWTokens.sourceSHA256, "18180aa767b87b8ac0bb767622e172328d95145817a1475a840905eec55b4315")
        let bundle = Bundle(for: ChainAssetListViewController.self)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection(traitsFrom: [
                    UITraitCollection(userInterfaceStyle: style),
                    UITraitCollection(accessibilityContrast: contrast)
                ])
                for name in FWTokens.colorsets {
                    let color = try XCTUnwrap(UIColor(named: name, in: bundle, compatibleWith: traits), name)
                    XCTAssertGreaterThan(color.resolvedColor(with: traits).cgColor.alpha, 0, name)
                }
            }
        }
    }

    @MainActor
    func testIncreasedContrastUsesTheGeneratedAlternateTextColor() throws {
        let color = try XCTUnwrap(UIColor(named: "fwTextSecondary", in: Bundle(for: ChainAssetListViewController.self), compatibleWith: nil))
        let normal = color.resolvedColor(with: UITraitCollection(accessibilityContrast: .normal))
        let high = color.resolvedColor(with: UITraitCollection(accessibilityContrast: .high))
        XCTAssertFalse(normal.isEqual(high))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(high.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 213 / 255.0, accuracy: 0.001)
        XCTAssertEqual(green, 218 / 255.0, accuracy: 0.001)
        XCTAssertEqual(blue, 234 / 255.0, accuracy: 0.001)
        XCTAssertEqual(alpha, 1)
    }
}

private final class TokenLensOutputSpy: ChainAssetListViewOutput {
    var selectedAssets: [AssetKey] = []
    var lenses: [PortfolioLens] = []
    var groupActions: [SwipableCellButtonType] = []
    func didLoad(view _: ChainAssetListViewInput) {}
    func didSelectViewModel(_ viewModel: ChainAccountBalanceCellViewModel) { selectedAssets.append(viewModel.chainAsset.assetKey) }
    func didTapAction(actionType _: SwipableCellButtonType, viewModel _: ChainAccountBalanceCellViewModel) {}
    func didSelectLens(_ lens: PortfolioLens, walletId _: String) { lenses.append(lens) }
    func didTapTokenAction(actionType: SwipableCellButtonType, groupId _: String, walletId _: String) { groupActions.append(actionType) }
    func didPullToRefresh() {}
    func didTapManageAsset() {}
    func didTapHiddenAssetsNotIncluded() {}
    func didTapTestnetAssetsNotIncluded() {}
    func didTapReviewHiddenFunds() {}
    func didTapKeepHiddenFunds(assetKeys _: [AssetKey]) {}
    func didFinishManageAssetAnimate() {}
    func didTapResolveNetworkIssue(for _: ChainModel) {}
    func didTapResolveAccountIssue(for _: ChainModel) {}
}
