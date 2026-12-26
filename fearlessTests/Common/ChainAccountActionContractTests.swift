import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ChainAccountActionContractTests: XCTestCase {
    func testSetupPublishesRealWalletAndNetworkModel() async throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.setup()
        await fixture.flush()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertEqual(fixture.view.lastModel?.walletName, fixture.wallet.name)
        XCTAssertEqual(fixture.view.lastModel?.selectedChainName, fixture.asset.chain.name)
    }

    func testPullToRefreshRequestsOneDataUpdate() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didPullToRefresh()
        XCTAssertEqual(fixture.interactor.updates, 1)
    }

    func testBackClosesPresentedScreen() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.closes, 1)
    }

    func testCopyAddressPresentsStatusWithoutNavigation() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.addressDidCopied()
        XCTAssertEqual(fixture.router.copied, 1)
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testSendReceiveCrossChainSwapAndLockedActionsCarryExactContext() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didTapSendButton()
        fixture.presenter.didTapReceiveButton()
        fixture.presenter.didTapCrossChainButton()
        fixture.presenter.didTapPolkaswapButton()
        fixture.presenter.didTapLockedInfoButton()
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["send", "receive", "crossChain", "swap", "locked"])
        XCTAssertTrue(
            fixture.router.routes
                .allSatisfy {
                    $0.asset.chainAssetId == fixture.asset.chainAssetId && $0.wallet.metaId == fixture.wallet.metaId
                }
        )
    }

    func testTonTestnetOpensTonSwapInsteadOfPolkaswap() throws {
        let chain = UniversalWalletRegistry.tonTestnetChainModel
        let asset = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first))
        let fixture = try ChainAccountContractFixture(asset: asset)
        fixture.presenter.didTapPolkaswapButton()
        XCTAssertEqual(fixture.router.tonSwapWallets, [fixture.wallet.metaId])
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testTairaDoesNotOpenGenericTransferFlow() throws {
        let fixture = try ChainAccountContractFixture(
            asset: ChainAccountContractFixture
                .asset(chain: UniversalWalletRegistry.taira.chainId)
        )
        fixture.presenter.didTapSendButton()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testNexusDoesNotOpenGenericTransferFlow() throws {
        let fixture = try ChainAccountContractFixture(
            asset: ChainAccountContractFixture
                .asset(chain: UniversalWalletRegistry.nexus.chainId)
        )
        fixture.presenter.didTapSendButton()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testExportOptionsRequestUsesCurrentWalletAddress() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didTapOptionsButton()
        XCTAssertEqual(
            fixture.interactor.addresses,
            [try XCTUnwrap(fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())]
        )
    }

    func testExportActionCarriesExactOptionsAddressAndWallet() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed, .keystore])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(0)
        let export = try XCTUnwrap(fixture.router.exports.first)
        XCTAssertEqual(export.address, fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(export.chain.chainId, fixture.asset.chain.chainId)
        XCTAssertEqual(export.options, [.seed, .keystore])
        XCTAssertEqual(export.wallet.metaId, fixture.wallet.metaId)
    }

    func testSwitchNodeActionUsesCurrentChain() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(1)
        XCTAssertEqual(fixture.router.nodes.map(\.chainId), [fixture.asset.chain.chainId])
    }

    func testClaimActionAppearsOnlyWhenLegacyClaimAvailable() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [])
        XCTAssertEqual(fixture.router.actions.count, 3)
        fixture.interactor.claimAvailable = true
        fixture.presenter.didReceiveExportOptions(options: [])
        XCTAssertEqual(fixture.router.actions.count, 4)
        try XCTUnwrap(fixture.router.actionCallbacks.last)(3)
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["claim"])
    }

    func testImportReplacementCarriesOriginalWalletAndChain() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(2)
        try XCTUnwrap(fixture.router.replacementCallbacks.last)(1)
        XCTAssertEqual(fixture.router.imported.first?.meta.metaId, fixture.wallet.metaId)
        XCTAssertEqual(fixture.router.imported.first?.chain.chainId, fixture.asset.chain.chainId)
    }

    func testCreateReplacementRequiresExplicitWarningAcknowledgement() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(2)
        try XCTUnwrap(fixture.router.replacementCallbacks.last)(0)
        XCTAssertTrue(fixture.router.created.isEmpty)
        XCTAssertEqual(fixture.router.sheets.count, 1)
        try XCTUnwrap(fixture.router.sheets.last?.actions.first?.handler)()
        XCTAssertEqual(fixture.router.created.first?.meta.metaId, fixture.wallet.metaId)
    }

    func testHeldExportActionCannotSwitchToAnotherWallet() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        let callback = try XCTUnwrap(fixture.router.actionCallbacks.last)
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        callback(0)
        XCTAssertTrue(fixture.router.exports.isEmpty)
    }

    func testHeldExportActionCannotSwitchToAnotherAssetContext() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        let callback = try XCTUnwrap(fixture.router.actionCallbacks.last)
        fixture.interactor.chainAsset = ChainAccountContractFixture.asset(chain: "replacement")
        fixture.presenter.didUpdate(chainAsset: fixture.asset)
        callback(0)
        XCTAssertTrue(fixture.router.exports.isEmpty)
    }

    func testHeldCreateWarningCannotActAfterWalletReplacement() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(2)
        try XCTUnwrap(fixture.router.replacementCallbacks.last)(0)
        let confirm = try XCTUnwrap(fixture.router.sheets.last?.actions.first?.handler)
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        confirm()
        XCTAssertTrue(fixture.router.created.isEmpty)
    }

    func testHeldReplacementChoiceCannotActAfterWalletReplacement() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        try XCTUnwrap(fixture.router.actionCallbacks.last)(2)
        let callback = try XCTUnwrap(fixture.router.replacementCallbacks.last)
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        callback(1)
        XCTAssertTrue(fixture.router.imported.isEmpty)
    }

    func testExtendedNetworkPickerIncludesCurrentChainAndDeduplicatesOptions() throws {
        let fixture = try ChainAccountContractFixture()
        let other = ChainAccountContractFixture.asset(id: "other").asset
        let original = fixture.asset
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: original.chain.chainId,
            paraId: nil,
            name: original.chain.name,
            assets: [original.asset, other],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        fixture.interactor.availableChainAssets = [
            ChainAsset(chain: chain, asset: original.asset),
            ChainAsset(chain: chain, asset: other)
        ]
        fixture.presenter.didTapSelectNetwork()
        XCTAssertEqual(fixture.router.selections.first?.0, fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.router.selections.first?.1?.count, 1)
        XCTAssertTrue(fixture.router.selectionDelegate === fixture.presenter)
    }

    func testSimpleNetworkPickerDoesNotPreselectSingleNetwork() throws {
        let fixture = try ChainAccountContractFixture(mode: .simple)
        fixture.presenter.didTapSelectNetwork()
        XCTAssertNil(fixture.router.selections.first?.0)
    }

    func testExtendedNetworkSelectionRequestsInteractorUpdate() throws {
        let fixture = try ChainAccountContractFixture()
        let chain = ChainAccountContractFixture.asset(chain: "new").chain
        fixture.presenter.chainSelection(view: ChainAccountNetworkView(), didCompleteWith: chain, contextTag: nil)
        XCTAssertEqual(fixture.interactor.chains.map(\.chainId), [chain.chainId])
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testSimpleNetworkSelectionOpensDetailsWithCurrentAsset() throws {
        let fixture = try ChainAccountContractFixture(mode: .simple)
        let chain = ChainAccountContractFixture.asset(chain: "new").chain
        fixture.presenter.chainSelection(view: ChainAccountNetworkView(), didCompleteWith: chain, contextTag: nil)
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(route.kind, "details")
        XCTAssertEqual(route.asset.chain.chainId, chain.chainId)
        XCTAssertEqual(route.asset.asset.id, fixture.asset.asset.id)
        XCTAssertEqual(route.wallet.metaId, fixture.wallet.metaId)
    }

    func testCancelledNetworkPickerDoesNotNavigateOrUpdate() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.chainSelection(view: ChainAccountNetworkView(), didCompleteWith: nil, contextTag: nil)
        XCTAssertTrue(fixture.interactor.chains.isEmpty)
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testSimpleAvailableAssetsRefreshBalanceModuleWithExactWallet() throws {
        let fixture = try ChainAccountContractFixture(mode: .simple)
        fixture.presenter.didReceive(availableChainAssets: [fixture.asset])
        guard case let .chainAssets(assets, wallet) = try XCTUnwrap(fixture.balanceModule.replacements.last)
        else { return XCTFail("Expected aggregate asset module") }
        XCTAssertEqual(assets.map(\.chainAssetId), [fixture.asset.chainAssetId])
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
    }

    func testExtendedAvailableAssetsDoNotReplaceSingleAssetModule() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceive(availableChainAssets: [fixture.asset])
        XCTAssertTrue(fixture.balanceModule.replacements.isEmpty)
    }

    func testExtendedAssetUpdateRefreshesBalanceAndHistoryContext() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didUpdate(chainAsset: fixture.asset)
        guard case let .chainAsset(wallet, asset) = try XCTUnwrap(fixture.balanceModule.replacements.last)
        else { return XCTFail("Expected single asset module") }
        XCTAssertEqual(asset.chainAssetId, fixture.asset.chainAssetId)
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual((fixture.module.history.first ?? nil)?.chainAssetId, fixture.asset.chainAssetId)
    }
}

final class ChainAccountNetworkView: UIViewController, SelectNetworkViewInput {
    func didReload() {}
    func bind(viewModel _: TextSearchViewModel?) {}
}
