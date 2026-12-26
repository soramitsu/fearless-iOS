import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The rows of the networks table and of the Settings lists: what each row
/// says, and that choosing a row selects it in the model.
extension CovM2 {
    @MainActor
    @Suite struct CovM2TableRowsTests {
        private static let paneSize = CGSize(width: 1200, height: 800)
        private static let tabSize = CGSize(width: 640, height: 700)

        /// Selects a row the way a click does: through the table.
        private func select(row: Int, in table: NSTableView) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }

        // MARK: Networks pane

        @Test func networksTableNamesEachNetworkItsAssetsAndItsState() async throws {
            let gallery = try await CovM2Gallery.render(.networks, size: Self.paneSize)
            defer { gallery.close() }
            let app = gallery.app
            let host = gallery.window
            #expect(await host.waitForRows { $0.has("Unavailable") })
            let rows = host.rowsTree
            // Kusama failed in this scenario; Polkadot synced.
            #expect(rows.has(PreviewCatalog.kusama.name))
            #expect(rows.has(PreviewCatalog.polkadot.name))
            #expect(rows.has("Synced"))
            #expect(rows.elements.filter { $0.label == "Unavailable" }.count == app.portfolio.failedChains.count)
            #expect(rows.has(Ecosystem.substrate.displayName))
            #expect(rows.has(Ecosystem.evm.displayName))
            let dotSymbols = app.portfolio.assets.filter { $0.chainID == PreviewCatalog.polkadot.id }.map(\.symbol).joined(separator: ", ")
            #expect(rows.has(dotSymbols), "the assets column lists the network's symbols")
            #expect(!rows.has("Testnet"), "test networks are hidden")

            // Test networks appear with their mark once shown.
            app.settings.showTestnets = true
            #expect(await host.waitForRows { $0.has("Testnet") && $0.has(PreviewCatalog.sepolia.name) })
        }

        @Test func choosingARowSelectsTheNetworkForTheInspector() async throws {
            let gallery = try await CovM2Gallery.render(.networks, size: Self.paneSize)
            defer { gallery.close() }
            let app = gallery.app
            let host = gallery.window
            // The failed network is selected first, with Retry in the inspector.
            #expect(await host.waitFor { $0.button("Retry") != nil })
            let table = try #require(host.tables.first)
            let visible = app.portfolio.chains.filter { !$0.isTestnet }
            let index = try #require(visible.firstIndex { $0.id == PreviewCatalog.polkadot.id })
            select(row: index, in: table)
            #expect(await waitUntil { app.selectedNetworkID == PreviewCatalog.polkadot.id })
            #expect(await host.waitFor { $0.button("Receive on \(PreviewCatalog.polkadot.name)…") != nil && $0.button("Retry") == nil })
        }

        @Test func aNetworkStillLoadingSaysSyncing() async throws {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let gate = CovM2Gate()
            let services = WalletServices(
                vault: base.vault,
                wallets: base.wallets,
                catalog: base.catalog,
                nodes: base.nodes,
                balances: CovM2SlowBalances(base: base.balances, gate: gate, chain: PreviewCatalog.kusama.id),
                prices: base.prices,
                transfers: base.transfers,
                activity: base.activity
            )
            let app = AppModel(services: services, settings: makeSettings())
            gate.close()
            defer { gate.open() }
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main && app.selectedWallet != nil })
            app.section = .networks
            let host = CovM2Host(RootView(app: app).frame(minWidth: 900, minHeight: 600), size: Self.paneSize)
            defer { host.close() }
            #expect(await host.waitForRows { $0.has("Syncing") })
            if case .syncing? = app.portfolio.chainSync[PreviewCatalog.kusama.id] {} else { Issue.record("Kusama should still be syncing") }

            gate.open()
            #expect(await waitUntil { app.portfolio.chainSync[PreviewCatalog.kusama.id] == .synced })
            #expect(await host.waitForRows { !$0.has("Syncing") && $0.has("Synced") })
        }

        @Test func aWatchWalletHasNoAccountOnTheOtherEcosystem() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main && app.selectedWallet != nil })
            await app.selectWallet(PreviewSampleData.watchWalletID)
            let wallet = try #require(app.selectedWallet)
            let missing = Ecosystem.allCases.filter { !wallet.ecosystems.contains($0) }
            try #require(!missing.isEmpty, "the watch wallet follows one ecosystem")
            app.section = .networks
            let host = CovM2Host(RootView(app: app).frame(minWidth: 900, minHeight: 600), size: Self.paneSize)
            defer { host.close() }
            let without = app.portfolio.chains.filter { !$0.isTestnet && missing.contains($0.ecosystem) }.count
            try #require(without > 0)
            // Every network of the other ecosystem says so instead of a state.
            #expect(await host.waitForRows { tree in tree.elements.filter { $0.matches("No account") }.count == without })
        }

        @Test func theInspectorCopiesAndReceivesOnTheChosenNetwork() async throws {
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("covm2-\(UUID().uuidString)"))
            defer { pasteboard.releaseGlobally() }
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: makeSettings(), clipboard: Clipboard(pasteboard: pasteboard))
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main && app.selectedWallet != nil && app.portfolio.lastUpdated != nil })
            let wallet = try #require(app.selectedWallet)
            app.section = .networks
            app.settings.inspectorVisible = true
            app.selectedNetworkID = PreviewCatalog.polkadot.id
            let host = CovM2Host(RootView(app: app).frame(minWidth: 900, minHeight: 600), size: Self.paneSize)
            defer { host.close() }

            #expect(await host.press("Copy Address"))
            let address = try await services.wallets.address(of: wallet.id, on: PreviewCatalog.polkadot.id)
            #expect(await waitUntil { pasteboard.string(forType: .string) == address }, "the wallet's Polkadot address is copied")

            #expect(await host.press("Receive on \(PreviewCatalog.polkadot.name)…"))
            #expect(await waitUntil {
                if case .receive? = app.sheet { return true }
                return false
            })

            // The checkbox above the table shows and hides test networks.
            let showTestnets = app.settings.showTestnets
            let checkbox = try #require(host.tree.elements.first { $0.role == NSAccessibility.Role.checkBox.rawValue && $0.contains("Show testnets") })
            _ = checkbox.press()
            #expect(await waitUntil { app.settings.showTestnets != showTestnets })
        }

        // MARK: Settings lists

        @Test func walletListMarksTheWalletWithoutABackup() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let host = gallery.window
            #expect(await host.waitForRows { $0.has("Main Wallet") && $0.has("Savings") })
            let rows = host.rowsTree
            #expect(rows.has("Treasury (watch)"))
            #expect(rows.has(WalletOrigin.created.displayName))
            #expect(rows.has(WalletOrigin.mnemonic.displayName))
            #expect(rows.has(WalletOrigin.watchOnly.displayName))
            // Only the created wallet that was never backed up carries the mark.
            #expect(rows.elements.filter { $0.label == "Not backed up" }.count == model.wallets.filter { model.needsBackup($0) }.count)
            #expect(rows.elements.filter { $0.label == "Not backed up" }.count == 1)
        }

        @Test func choosingAWalletRowSelectsItForEditing() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let host = gallery.window
            #expect(await host.waitForRows { $0.has("Savings") })
            let table = try #require(host.tables.first)
            let index = try #require(model.wallets.firstIndex { $0.id == PreviewSampleData.watchWalletID })
            select(row: index, in: table)
            #expect(await waitUntil { model.selectedWalletID == PreviewSampleData.watchWalletID })
            #expect(model.renameText == "Treasury (watch)")
            #expect(await host.waitFor { $0.button("Delete Wallet…") != nil && $0.button("Export JSON…") == nil })
        }

        @Test func networkListMarksTestNetworksAndShowsTheChosenNetworksNodes() async throws {
            let gallery = try await CovM2Gallery.render(.settingsNetworks, size: Self.tabSize)
            defer { gallery.close() }
            let app = gallery.app
            let host = gallery.window
            let chains = app.portfolio.chains
            let first = try #require(chains.first)
            #expect(await host.waitFor { $0.hasFragment("\(first.name) Node") })
            #expect(await host.waitForRows { $0.has(first.name) })
            let table = try #require(host.tables.first)
            let shown = chains.prefix(table.rows(in: table.visibleRect).length)
            let rows = host.rowsTree
            #expect(shown.allSatisfy { rows.has($0.name) })
            #expect(rows.elements.filter { $0.label == "Test" }.count == shown.filter(\.isTestnet).count, "test networks are marked")

            let second = try #require(chains.dropFirst().first)
            select(row: 1, in: table)
            #expect(await host.waitFor { $0.hasFragment("\(second.name) Node") })
            #expect(await waitUntil { app.settingsNodes.chain?.id == second.id })

            // No network chosen: the pane asks for one and the editor has no network.
            table.deselectAll(nil)
            #expect(await host.waitFor { $0.hasFragment("Select a network.") })
            #expect(await waitUntil { app.settingsNodes.chain == nil })
            #expect(!host.tree.hasFragment("Fearless reads balances and sends transfers through this node."))
        }
    }
}

/// Balances that hold one network's answer until the test opens the gate.
struct CovM2SlowBalances: BalanceServicing {
    let base: any BalanceServicing
    let gate: CovM2Gate
    let chain: ChainID

    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>] {
        if assets.contains(where: { $0.chainID == chain }) { await gate.pass() }
        return await base.balances(of: walletID, assets: assets)
    }
}
