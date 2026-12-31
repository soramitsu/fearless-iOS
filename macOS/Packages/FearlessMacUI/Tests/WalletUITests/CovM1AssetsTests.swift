import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The assets table, its filters and empty states, and the inspector.
    @MainActor
    @Suite("Assets and inspector")
    struct CovM1AssetsTests {
        private func renderMain(_ app: AppModel, size: CGSize = CGSize(width: 1400, height: 1000)) async -> CovM1Window {
            app.section = .assets
            let window = CovM1Window(AssetsView(app: app), size: size)
            await window.pump(0.2)
            return window
        }

        private func renderInspector(_ app: AppModel, row: AssetRow?) async -> CovM1Window {
            let window = CovM1Window(AssetInspector(app: app, row: row), size: CGSize(width: 340, height: 1200))
            await window.pump(0.1)
            return window
        }

        private func row(_ app: AppModel, _ asset: Asset) throws -> AssetRow {
            try #require(app.portfolio.rows(for: app.selectedWallet).first { $0.id == asset.id })
        }

        // MARK: Table

        @Test func theEcosystemFilterNarrowsTheTable() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderMain(app)
            defer { window.close() }
            let all = app.assetFilter.apply(to: app.portfolio.rows(for: app.selectedWallet))
            #expect(window.snapshot().has("\(all.count) assets"))
            #expect(await window.press("Polkadot"))
            await window.pump(0.1)
            let substrate = all.filter { $0.chain.ecosystem == .substrate }.count
            #expect(window.snapshot().has("\(substrate) assets"))
            #expect(await window.press("Ethereum & EVM"))
            await window.pump(0.1)
            let evm = all.filter { $0.chain.ecosystem == .evm }.count
            #expect(window.snapshot().has("\(evm) assets"))
            #expect(window.tableRowCounts.contains(evm))
        }

        @Test func hideZeroBalancesIsACheckbox() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderMain(app)
            defer { window.close() }
            #expect(!app.settings.hideZeroBalances)
            #expect(await window.press("Hide zero balances"))
            #expect(app.settings.hideZeroBalances)
            await window.pump(0.1)
            let shown = app.assetFilter.apply(to: app.portfolio.rows(for: app.selectedWallet)).count
            #expect(window.snapshot().has("\(shown) assets"))
        }

        @Test func aSearchWithoutMatchesOffersToClearIt() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.searchText = "zzzz"
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("No Results"))
            #expect(snapshot.has("No asset matches “zzzz”."))
            #expect(snapshot.has("0 assets"))
            #expect(await window.press("Clear Search"))
            #expect(app.searchText.isEmpty)
        }

        @Test func searchHidesExcludedAssetDetailsAndRetryActions() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(PreviewScenario(failingChains: [PreviewCatalog.kusama.id]))
            app.settings.inspectorVisible = true
            app.selectedAssetID = PreviewCatalog.dot.id
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("Kusama: Network problem"))
            #expect(!window.snapshot().has("No Asset Selected"))

            app.searchText = "BNB"
            await window.pump(0.2)
            let filtered = window.snapshot()
            #expect(filtered.has("1 asset"))
            #expect(filtered.has("No Asset Selected"))
            #expect(app.selectedAssetID == nil)
            #expect(!filtered.has("Kusama: Network problem"))
            #expect(filtered.button("Retry") == nil)

            app.searchText = ""
            await window.pump(0.2)
            #expect(window.snapshot().has("Kusama: Network problem"))
            #expect(app.selectedAssetID == nil)
        }

        @Test func filteringByEcosystemHidesThePreviousNetworksInspector() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.settings.inspectorVisible = true
            app.selectedAssetID = PreviewCatalog.dot.id
            let window = await renderMain(app)
            defer { window.close() }
            #expect(!window.snapshot().has("No Asset Selected"))
            #expect(await window.press("Ethereum & EVM"))
            await window.pump(0.2)
            #expect(window.snapshot().has("No Asset Selected"))
            #expect(app.selectedAssetID == nil)
        }

        @Test func aSearchWithOneMatchCountsOneAsset() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.searchText = "BNB"
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("1 asset"))
            #expect(window.tableRowCounts.contains(1))
        }

        @Test func whitespaceDoesNotTurnAnEmptyPortfolioIntoASearchMiss() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.settings.hiddenAssetKeys = Set(app.portfolio.rows(for: app.selectedWallet).map(\.id.description))
            app.searchText = "   "
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("No Assets to Show"))
            #expect(window.snapshot().button("Clear Search") == nil)
        }

        @Test func everythingFilteredOutOffersToShowZeroBalances() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.settings.hiddenAssetKeys = Set(app.portfolio.rows(for: app.selectedWallet).map(\.id.description))
            app.settings.hideZeroBalances = true
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("No Assets to Show"))
            #expect(await window.press("Show Zero Balances"))
            #expect(!app.settings.hideZeroBalances)
        }

        @Test func beforeTheCatalogLoadsTheTableWaits() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(catalog: { CovM1Catalog(base: $0, gate: gate) })
            let (app, _) = try await CovM1Make.startedApp(services: services)
            app.selectedAssetID = PreviewCatalog.dot.id
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("Loading assets…"))
            #expect(app.selectedAssetID == PreviewCatalog.dot.id)
            await gate.open()
            #expect(await window.waitFor("assets"))
            #expect(app.selectedAssetID == PreviewCatalog.dot.id)
        }

        @Test func loadingAndFailedBalancesShowInTheBalanceColumn() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(
                PreviewScenario(failingChains: [PreviewCatalog.kusama.id]),
                balances: { CovM1Balances(base: $0, gate: gate, heldChains: [PreviewCatalog.polkadot.id]) }
            )
            let (app, _) = try await CovM1Make.startedApp(services: services)
            #expect(await waitUntil { app.portfolio.chainSync[PreviewCatalog.kusama.id] != nil && app.portfolio.chainSync[PreviewCatalog.kusama.id] != .syncing })
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Loading balance"))
            #expect(snapshot.has("Balance unavailable: Network problem"))
            await gate.open()
            #expect(await waitUntil { !app.portfolio.isRefreshing })
        }

        @Test func aSingleEcosystemWalletHasNoEcosystemFilter() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            app.selectedAssetID = PreviewCatalog.dot.id
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(!snapshot.nodes.contains { $0.role == "AXRadioButton" && $0.label == "Ethereum & EVM" })
            #expect(snapshot.button("Send")?.enabled == false)
        }

        @Test func balanceCellsShowEachState() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let loaded = try row(app, PreviewCatalog.dot)
            var loading = loaded
            loading.balance = .loading
            var failed = loaded
            failed.balance = .failed("node gone")
            let window = CovM1Window(VStack { BalanceCell(row: loaded); BalanceCell(row: loading); BalanceCell(row: failed) }, size: CGSize(width: 300, height: 120))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.has("1,250.5 DOT"))
            #expect(snapshot.has("Loading balance"))
            #expect(snapshot.has("Balance unavailable: node gone"))
        }

        // MARK: Context menu

        @Test func theContextMenuCopiesSendsReceivesAndHides() async throws {
            let (app, pasteboard) = try await CovM1Make.unlockedApp()
            let dot = try row(app, PreviewCatalog.dot)
            let window = CovM1Window(VStack { AssetContextMenu(app: app, row: dot) }, size: CGSize(width: 360, height: 260))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.button("Show in Subscan")?.enabled == true)

            #expect(await window.press("Copy Polkadot Address"))
            #expect(await waitUntil { pasteboard.string(forType: .string) == PreviewSampleData.alice.polkadot })
            #expect(app.toast?.text == "Polkadot address copied")

            #expect(await window.press("Send DOT…"))
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.assetID == PreviewCatalog.dot.id)
            app.dismissSheet()

            #expect(await window.press("Receive on Polkadot…"))
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.chainID == PreviewCatalog.polkadot.id)
            app.dismissSheet()

            #expect(await window.press("Hide DOT on Polkadot"))
            #expect(app.settings.isHidden(PreviewCatalog.dot.id))
            #expect(app.toast?.text == "Asset hidden. Show it again in Settings.")
        }

        @Test func aWatchOnlyWalletsContextMenuCannotSend() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            let dot = try row(app, PreviewCatalog.dot)
            let window = CovM1Window(VStack { AssetContextMenu(app: app, row: dot) }, size: CGSize(width: 360, height: 260))
            defer { window.close() }
            await window.pump(0.1)
            #expect(window.snapshot().button("Send DOT…")?.enabled == false)
        }

        @Test func aSecondaryClickOnARowBuildsThatRowsMenu() async throws {
            let (app, pasteboard) = try await CovM1Make.unlockedApp()
            let window = await renderMain(app)
            defer { window.close() }
            let shown = app.assetFilter.apply(to: app.portfolio.rows(for: app.selectedWallet)).count
            let table = try #require(CovM1AX.tables(in: window.host).first { $0.numberOfRows == shown })
            let menus = (0..<table.numberOfRows).compactMap { window.contextMenu(forRow: $0, in: table) }
            #expect(menus.count == shown, "every row has a menu")
            let ksm = try #require(menus.first { $0.indexOfItem(withTitle: "Hide KSM on Kusama") >= 0 })
            #expect(ksm.items.map(\.title).filter { !$0.isEmpty } == ["Copy Kusama Address", "Send KSM…", "Receive on Kusama…", "Show in Subscan", "Hide KSM on Kusama"])

            #expect(await window.choose("Copy Kusama Address", in: ksm))
            #expect(await waitUntil { pasteboard.string(forType: .string) == PreviewSampleData.alice.kusama })
            #expect(await window.choose("Send KSM…", in: ksm))
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.assetID == PreviewCatalog.ksm.id)
            app.dismissSheet()
            #expect(await window.choose("Receive on Kusama…", in: ksm))
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.chainID == PreviewCatalog.kusama.id)
            app.dismissSheet()

            #expect(await window.choose("Hide KSM on Kusama", in: ksm))
            #expect(app.settings.isHidden(PreviewCatalog.ksm.id))
            #expect(await window.waitFor("\(shown - 1) assets"))
            #expect(window.tableRowCounts.contains(shown - 1))
        }

        @Test func anExplorerLookupThatFailsIsReportedInsteadOfOpeningABrowser() async throws {
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, failAddress: .unsupportedChain) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let dot = try row(app, PreviewCatalog.dot)
            let window = CovM1Window(VStack { AssetContextMenu(app: app, row: dot) }, size: CGSize(width: 360, height: 260))
            defer { window.close() }
            await window.pump(0.1)
            #expect(app.toast == nil)
            #expect(await window.press("Show in Subscan"))
            #expect(await waitUntil { app.toast?.symbol == "exclamationmark.triangle" })
            #expect(app.toast?.text == "This network is not supported yet.")
        }

        // MARK: Inspector

        @Test func withoutASelectionTheInspectorSaysSo() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderInspector(app, row: nil)
            defer { window.close() }
            #expect(window.snapshot().has("No Asset Selected"))
        }

        @Test func anERC20TokenShowsItsContract() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.usdtEthereum))
            defer { window.close() }
            #expect(await window.waitFor("Your Ethereum Address"))
            #expect(await window.waitFor("Copy"))
            let snapshot = window.snapshot()
            #expect(snapshot.has("Type, ERC-20 token"))
            #expect(snapshot.has("Contract"))
            #expect(snapshot.has("Decimals, 6"))
            #expect(snapshot.has("Etherscan"))
            #expect(!snapshot.has("Minimum balance"))
        }

        @Test func anAssetHubTokenShowsItsAssetID() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.usdtAssetHub))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Type, Asset Hub token"))
            #expect(snapshot.has("Asset ID, 1984"))
            #expect(snapshot.has("Minimum balance, 0.01 USDT"))
        }

        @Test func aSoraAssetIsLabeledAsASoraToken() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let id = "0x020004" + String(repeating: "00", count: 29)
            let token = Asset(id: PolkaswapAsset.val.assetID, symbol: "VAL", name: "Validator Token",
                              decimals: 18, kind: .substrateAsset(id: id))
            let row = AssetRow(asset: token, chain: PreviewCatalog.sora, balance: .loading, price: nil)
            let window = await renderInspector(app, row: row)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Type, SORA token"))
            #expect(snapshot.has("Asset ID, " + id))
        }

        @Test func aTestnetAssetHasNoPriceFeed() async throws {
            let settings = makeSettings()
            settings.showTestnets = true
            let (app, _) = try await CovM1Make.unlockedApp(settings: settings)
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.wnd))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Testnet"))
            #expect(snapshot.has("This asset has no price feed."))
            #expect(snapshot.has("No value"), "the value of an unpriced asset reads as no value")
        }

        @Test func aPriceThatDidNotLoadIsReported() async throws {
            let services = CovM1Make.services(prices: { CovM1Prices(base: $0, fail: .network("down")) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.dot))
            defer { window.close() }
            #expect(window.snapshot().has("Price not loaded."))
        }

        @Test func aFailedBalanceOffersARetry() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(.balanceFailure)
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.ksm))
            defer { window.close() }
            #expect(window.snapshot().has("Network problem"))
            let before = try #require(app.portfolio.lastUpdated)
            #expect(await window.press("Retry"))
            #expect(await waitUntil { (app.portfolio.lastUpdated ?? before) > before })
        }

        @Test func aLoadingBalanceAndALoadingAddressShowProgress() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, addressGate: gate) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            var dot = try row(app, PreviewCatalog.dot)
            dot.balance = .loading
            let window = await renderInspector(app, row: dot)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Loading balance…"))
            #expect(snapshot.has("Loading address…"))
            await gate.open()
            #expect(await window.waitFor("Copy"))
        }

        @Test func anAddressThatCannotBeLoadedOffersARetry() async throws {
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, failAddress: .walletNotFound) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.dot))
            defer { window.close() }
            #expect(await window.waitFor("This wallet no longer exists."))
            #expect(await window.press("Retry"))
            #expect(await window.waitFor("This wallet no longer exists."))
        }

        @Test func aBalanceWithoutLocksHasNoSplitBar() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.usdcAssetHub))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Locked, 0 USDC"))
            #expect(snapshot.has("Transferable, 1,200.5 USDC"))
        }

        @Test func inspectorActionsSendReceiveAndHide() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.section = .assets
            app.selectedAssetID = PreviewCatalog.eth.id
            let window = await renderInspector(app, row: try row(app, PreviewCatalog.eth))
            defer { window.close() }
            #expect(await window.press("Send"))
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.assetID == PreviewCatalog.eth.id)
            app.dismissSheet()
            #expect(await window.press("Receive"))
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.chainID == PreviewCatalog.ethereum.id)
            app.dismissSheet()
            #expect(await window.press("Hide This Asset"))
            #expect(app.settings.isHidden(PreviewCatalog.eth.id))
            #expect(app.selectedAssetID == nil)
        }
    }
}
