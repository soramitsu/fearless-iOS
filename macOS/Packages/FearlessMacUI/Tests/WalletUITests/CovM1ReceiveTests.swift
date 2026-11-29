import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The receive sheet in its loading, failed and loaded states and its
    /// model's warning line. Copy and Share are not pressed: they would
    /// reach the user's pasteboard or open a sharing picker.
    @MainActor
    @Suite("Receive sheet")
    struct CovM1ReceiveTests {
        private final class CovM1Calls {
            var explorer: [URL] = []
            var closed = 0
        }

        private func wallet(_ services: WalletServices, _ id: WalletID = PreviewSampleData.mainWalletID) async throws -> Wallet {
            try #require(try await services.wallets.wallets().first { $0.id == id })
        }

        private func render(_ model: ReceiveModel, calls: CovM1Calls) async -> CovM1Window {
            let window = CovM1Window(ReceiveSheet(model: model, onShowExplorer: { calls.explorer.append($0) }, onClose: { calls.closed += 1 }), size: CGSize(width: 460, height: 600))
            await window.pump(0.1)
            return window
        }

        @Test func theExplorerAndDoneButtonsReportToTheOwner() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = ReceiveModel(wallet: try await wallet(services), chains: [PreviewCatalog.polkadot, PreviewCatalog.kusama], assets: [PreviewCatalog.dot, PreviewCatalog.ksm], initialChainID: nil, services: services)
            let calls = CovM1Calls()
            let window = await render(model, calls: calls)
            defer { window.close() }
            #expect(await window.waitFor("Your Polkadot address"))
            #expect(await window.press("Subscan"))
            #expect(calls.explorer == [try #require(model.explorerURL)])
            #expect(calls.explorer.first?.absoluteString.contains(PreviewSampleData.alice.polkadot) == true)
            #expect(await window.press("Done"))
            #expect(calls.closed == 1)

            await model.select(PreviewCatalog.kusama.id)
            #expect(await window.waitFor("Your Kusama address"))
            #expect(window.snapshot().has("Send only KSM on the Kusama network to this address."))
        }

        @Test func anAddressThatFailsOffersATryAgain() async throws {
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, failAddress: .unsupportedChain) })
            let model = ReceiveModel(wallet: try await wallet(services), chains: [PreviewCatalog.polkadot], assets: [PreviewCatalog.dot], initialChainID: nil, services: services)
            let calls = CovM1Calls()
            let window = await render(model, calls: calls)
            defer { window.close() }
            #expect(await window.waitFor("The address could not be loaded"))
            let snapshot = window.snapshot()
            #expect(snapshot.button("Share") == nil)
            #expect(snapshot.button("Subscan") == nil)
            #expect(await window.press("Try Again"))
            #expect(await window.waitFor("The address could not be loaded"))
            guard case .failed = model.state else {
                Issue.record("the address keeps failing")
                return
            }
        }

        @Test func whileTheAddressLoadsTheSheetSaysSo() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, addressGate: gate) })
            let model = ReceiveModel(wallet: try await wallet(services), chains: [PreviewCatalog.polkadot], assets: [PreviewCatalog.dot], initialChainID: nil, services: services)
            let window = await render(model, calls: CovM1Calls())
            defer { window.close() }
            #expect(window.snapshot().has("Loading your address…"))
            await gate.open()
            #expect(await window.waitFor("Your Polkadot address"))
        }

        @Test func aWalletWithoutNetworksCannotReceive() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = ReceiveModel(wallet: try await wallet(services), chains: [], assets: [], initialChainID: nil, services: services)
            #expect(model.warning.isEmpty)
            #expect(model.chain == nil)
            let window = await render(model, calls: CovM1Calls())
            defer { window.close() }
            #expect(await window.waitFor("This wallet has no account on the available networks."))
            #expect(model.explorerURL == nil)
        }

        @Test func aTestnetIsMarkedInThePicker() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = ReceiveModel(wallet: try await wallet(services), chains: [PreviewCatalog.polkadot, PreviewCatalog.westend], assets: [PreviewCatalog.dot, PreviewCatalog.wnd], initialChainID: PreviewCatalog.westend.id, services: services)
            let window = await render(model, calls: CovM1Calls())
            defer { window.close() }
            #expect(await window.waitFor("Your Westend address"))
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains { $0.role == "AXPopUpButton" && $0.value == "Westend (testnet)" })
            #expect(snapshot.has("Send only WND on the Westend network"))
        }

        @Test func theWarningListsEveryAssetOfTheNetwork() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let wallet = try await wallet(services)
            let assets = await services.catalog.assets()
            let hub = ReceiveModel(wallet: wallet, chains: [PreviewCatalog.polkadotAssetHub], assets: assets, initialChainID: nil, services: services)
            #expect(hub.warning.hasPrefix("Send only DOT, USDT and USDC on the Polkadot Asset Hub network"))
            let bare = ReceiveModel(wallet: wallet, chains: [PreviewCatalog.polkadot], assets: [], initialChainID: PreviewCatalog.kusama.id, services: services)
            #expect(bare.chainID == PreviewCatalog.polkadot.id, "an initial network the wallet lacks falls back to the first")
            #expect(bare.warning.hasPrefix("Send only assets on the Polkadot network"))
            await bare.select(PreviewCatalog.polkadot.id)
            #expect(bare.state == .loading, "selecting the current network changes nothing")
            await bare.select(PreviewCatalog.kusama.id)
            #expect(bare.chainID == PreviewCatalog.polkadot.id, "a network outside the list is ignored")
        }

        @Test func bitcoinReceiveUsesThePaymentAddress() async throws {
            let paymentAddress = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g"
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, paymentAddress: paymentAddress) })
            let chainID: ChainID = "bitcoin:mainnet"
            let assetID = AssetID.native(chainID)
            let chain = Chain(
                id: chainID, name: "Bitcoin", ecosystem: .bitcoin, isTestnet: false, nativeAssetID: assetID,
                explorer: Explorer(
                    name: "Mempool.space", transactionURLTemplate: nil,
                    accountURLTemplate: "https://mempool.space/address/{address}"
                )
            )
            let asset = Asset(id: assetID, symbol: "BTC", name: "Bitcoin", decimals: 8, kind: .native)
            let model = ReceiveModel(wallet: try await wallet(services), chains: [chain], assets: [asset], initialChainID: chainID, services: services)
            await model.load()
            #expect(model.address == paymentAddress)
            #expect(model.explorerURL?.lastPathComponent == paymentAddress)
            #expect(model.warning.hasPrefix("Send only BTC on the Bitcoin network"))
            #expect(IconLibrary.chainGlyph(named: "Bitcoin") != nil)
            #expect(IconLibrary.tokenIcon(named: "BTC") != nil)
            let row = AssetRow(asset: asset, chain: chain, balance: .loading, price: nil)
            #expect(row.displayDigits.maximum == 8)
            let issue = TransferIssueText.message(
                for: .belowMinimumAmount(minimum: amount("0.00000294", 8)),
                asset: asset, feeSymbol: "BTC", chain: chain, locale: posix
            )
            #expect(issue.field == .amount)
            #expect(issue.text.contains("0.00000294 BTC"))
        }
    }
}
