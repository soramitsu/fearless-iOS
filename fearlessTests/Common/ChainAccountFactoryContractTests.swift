import SSFModels
import XCTest
@testable import fearless

final class ChainAccountFactoryContractTests: XCTestCase {
    private let factory = ChainAccountViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())
    private let wallet = AccountGenerator.generateMetaAccount()

    func testNativeModelKeepsWalletNetworkAssetAndMode() {
        let asset = asset()
        let model = factory.buildChainAccountViewModel(chainAsset: asset, wallet: wallet, mode: .extended)
        XCTAssertEqual(model.walletName, wallet.name)
        XCTAssertEqual(model.selectedChainName, asset.chain.name)
        XCTAssertEqual(model.assetModel?.id, asset.asset.id)
        XCTAssertEqual(model.mode, .extended)
        XCTAssertTrue(model.sendButtonVisible)
        XCTAssertTrue(model.optionsButtonVisible)
        XCTAssertFalse(model.buyButtonVisible)
    }

    func testBuyIsOfferedOnlyWhereAProviderOpens() {
        func visible(_ chainAsset: ChainAsset) -> Bool {
            factory.buildChainAccountViewModel(chainAsset: chainAsset, wallet: wallet, mode: .extended).buyButtonVisible
        }
        XCTAssertTrue(visible(CovHChainAccountFixture.buyableChainAsset()))
        XCTAssertFalse(visible(CovHChainAccountFixture.buyableChainAsset(providers: [.ramp])), "Ramp refuses the app's key")
        XCTAssertFalse(visible(CovHChainAccountFixture.buyableChainAsset(providers: [])))
        XCTAssertFalse(visible(CovHChainAccountFixture.chainAsset(providers: [.moonpay])), "not the exact DOT asset")
    }

    func testSimpleModeIsPreservedForAggregateScreen() {
        XCTAssertEqual(
            factory.buildChainAccountViewModel(chainAsset: asset(), wallet: wallet, mode: .simple).mode,
            .simple
        )
    }

    func testSubstrateAddressMatchesExactWalletAccount() throws {
        let asset = asset()
        let model = factory.buildChainAccountViewModel(chainAsset: asset, wallet: wallet, mode: .extended)
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        XCTAssertEqual(model.address, try AddressFactory.address(for: account.accountId, chain: asset.chain))
    }

    func testEthereumAddressMatchesExactWalletAccount() throws {
        let asset = asset(options: [.ethereum])
        let model = factory.buildChainAccountViewModel(chainAsset: asset, wallet: wallet, mode: .extended)
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        XCTAssertEqual(model.address, try AddressFactory.address(for: account.accountId, chain: asset.chain))
    }

    func testOnlyCanonicalTestnetToncoinOffersTonSwap() throws {
        let chain = UniversalWalletRegistry.tonTestnetChainModel
        let native = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first))
        func visible(_ asset: ChainAsset) -> Bool {
            factory.buildChainAccountViewModel(chainAsset: asset, wallet: wallet, mode: .extended).polkaswapButtonVisible
        }
        XCTAssertTrue(visible(native))
        XCTAssertFalse(visible(ChainAsset(chain: chain, asset: asset().asset)))
        XCTAssertFalse(visible(asset(chain: "-239", options: [.polkaswap])))
        XCTAssertFalse(visible(asset(chain: "-3", options: [.testnet])))
    }

    func testPolkaswapAvailabilityFollowsChainOption() {
        let enabled = factory.buildChainAccountViewModel(
            chainAsset: asset(options: [.polkaswap]),
            wallet: wallet,
            mode: .extended
        )
        let disabled = factory.buildChainAccountViewModel(chainAsset: asset(), wallet: wallet, mode: .extended)
        XCTAssertTrue(enabled.polkaswapButtonVisible)
        XCTAssertFalse(disabled.polkaswapButtonVisible)
    }

    func testUnknownXcmRouteDoesNotShowCrossChainAction() {
        let model = factory.buildChainAccountViewModel(chainAsset: asset(), wallet: wallet, mode: .extended)
        XCTAssertFalse(model.xcmButtomVisible)
    }

    func testTairaHidesUnsupportedGenericTransferAndAccountOptions() {
        let model = factory.buildChainAccountViewModel(
            chainAsset: asset(chain: UniversalWalletRegistry.taira.chainId),
            wallet: wallet,
            mode: .extended
        )
        XCTAssertFalse(model.sendButtonVisible)
        XCTAssertFalse(model.optionsButtonVisible)
    }

    func testNexusHidesUnsupportedGenericTransferAndAccountOptions() {
        let model = factory.buildChainAccountViewModel(
            chainAsset: asset(chain: UniversalWalletRegistry.nexus.chainId),
            wallet: wallet,
            mode: .extended
        )
        XCTAssertFalse(model.sendButtonVisible)
        XCTAssertFalse(model.optionsButtonVisible)
    }

    func testEthereumBaseActionsOmitSubstrateNodePicker() {
        let actions = ChainAccountPresenter.baseActions(for: asset(options: [.ethereum]).chain)
        XCTAssertEqual(actions.count, 2)
        guard case .export = actions[0],
              case .replace = actions[1] else { return XCTFail("Expected export and replacement only") }
    }

    func testSubstrateBaseActionsIncludeNodePicker() {
        let actions = ChainAccountPresenter.baseActions(for: asset().chain)
        XCTAssertEqual(actions.count, 3)
        guard case .export = actions[0], case .switchNode = actions[1],
              case .replace = actions[2] else { return XCTFail("Expected substrate account actions") }
    }

    func testUniversalChainsDoNotExposeUnsupportedBaseActions() {
        for id in [UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.nexus.chainId] {
            XCTAssertTrue(ChainAccountPresenter.baseActions(for: asset(chain: id).chain).isEmpty)
        }
    }

    private func asset(chain id: String = "chain-account", options: [ChainOptions]? = nil) -> ChainAsset {
        let asset = SendPresenterFixture.chainAsset(chainId: id, symbol: "TOK", precision: 2).asset
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: id,
            paraId: nil,
            name: id,
            assets: [asset],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            options: options,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }
}
