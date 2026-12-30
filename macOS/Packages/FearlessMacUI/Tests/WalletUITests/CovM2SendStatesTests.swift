import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Send sheet states beyond the gallery: watch-only, network failures,
/// fiat entry, EVM assets, Touch ID and keep-alive off.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SendStatesTests {
        private static let size = CGSize(width: 540, height: 640)

        private func sheet(_ model: SendModel, hidden: Bool = false) async -> CovM2Host {
            let host = CovM2Host(SendSheet(model: model) {}.environment(\.balancesHidden, hidden), size: Self.size)
            await host.settle()
            return host
        }

        @Test func watchOnlyWalletExplainsItCannotSend() async throws {
            let fixture = try await Fixture.make(walletID: PreviewSampleData.watchWalletID)
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "1"
            await model.prepareNow()
            #expect(await host.waitFor { $0.hasFragment("This is a watch-only wallet.") })
            #expect(host.tree.button("Try Again") == nil)
        }

        @Test func networkFailureOffersTryAgain() async throws {
            let fixture = try await Fixture.make()
            let failing = PreviewWalletServices.make(scenario: PreviewScenario(failingChains: [PreviewCatalog.polkadot.id]).instant())
            let model = SendModel(wallet: fixture.wallet, rows: fixture.rows, initialAssetID: PreviewCatalog.dot.id, fiat: .usd, services: failing, locale: Locale(identifier: "en_US"), debounce: .zero)
            let host = await sheet(model)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "1"
            await model.prepareNow()
            let message = try #require(model.generalMessages.first { $0.isRetryable })
            #expect(await host.waitFor { $0.hasFragment(message.text) && $0.button("Try Again") != nil })
            #expect(await host.press("Try Again"))
            #expect(model.recipientText == PreviewSampleData.sampleRecipientPolkadot, "the input is kept")
        }

        @Test func fiatEntryShowsTheConvertedAmountAndTheUnitButton() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Amount unit: DOT. Switch unit" } })
            let unit = try #require(host.tree.elements.first { $0.label == "Amount unit: DOT. Switch unit" })
            #expect(unit.press())
            #expect(model.amountUnit == .fiat)
            model.amountText = "41.2"
            #expect(await host.waitFor { $0.hasFragment("≈ 10 DOT") })
            #expect(host.tree.elements.contains { $0.label == "Amount in USD" })

            // A malformed amount replaces the conversion with the problem.
            model.toggleAmountUnit()
            model.amountText = "0.00000000001"
            #expect(await host.waitFor { $0.hasFragment("Enter a number with at most 10 decimal places.") })
        }

        @Test func fiatEntryCanReturnToTokensAfterTheQuoteDisappears() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            model.toggleAmountUnit()
            model.amountText = "41.2"
            let host = await sheet(model)
            defer { host.close() }

            var row = try #require(model.selectedRow)
            row.price = nil
            model.updateRows([row])
            #expect(model.amountText == "41.2")
            #expect(model.parsedAmount == nil)
            #expect(await host.waitFor { $0.button("Amount unit: USD. Switch unit")?.enabled == true })
            #expect(await host.press("Amount unit: USD. Switch unit"))
            #expect(model.amountUnit == .asset)
            #expect(model.amountText.isEmpty)
            #expect(model.parsedAmount == nil)
            #expect(await host.waitFor { $0.button("Amount unit: DOT. Switch unit")?.enabled == false })
        }

        @Test func maxFillsTheAmountFromTheSheet() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            #expect(await host.press("Max"))
            #expect(await waitUntil { model.amountText == "749.4843" })
            #expect(await host.waitFor { $0.button("Continue")?.enabled == true })
        }

        @Test func droppedOrPastedAddressIsTrimmed() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            // The paste button reads the shared clipboard, so it is only checked to exist.
            #expect(host.tree.elements.contains { $0.label == "Paste address" && $0.isButton })
            model.setRecipient("  \(PreviewSampleData.sampleRecipientPolkadot)\n")
            await model.prepareNow()
            #expect(model.recipientText == PreviewSampleData.sampleRecipientPolkadot)
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Valid address" } })
        }

        @Test func evmAssetHasNoKeepAliveAndTotalsWithTheFeeAsset() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel(asset: PreviewCatalog.usdtEthereum)
            let host = await sheet(model)
            defer { host.close() }
            #expect(!model.isSubstrate)
            #expect(await host.waitFor { $0.hasFragment("Network fee") })
            #expect(!host.tree.hasFragment("Keep my account open"))
            model.recipientText = PreviewSampleData.sampleRecipientEVM
            model.amountText = "10"
            await model.review()
            #expect(model.stage == .review)
            #expect(await host.waitFor { $0.hasFragment("Review Transfer") })
            let tree = host.tree
            #expect(tree.hasFragment(" + "), "a fee in another asset is listed beside the amount")
            #expect(!tree.hasFragment("Kept open after the transfer"))
            #expect(!tree.hasFragment("May be closed by this transfer"))
        }

        @Test func keepAliveOffWarnsTheAccountMayClose() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            model.keepAlive = false
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "5"
            await model.review()
            #expect(await host.waitFor { $0.hasFragment("May be closed by this transfer") })
        }

        @Test func reviewWithTouchIDOffersIt() async throws {
            let fixture = try await Fixture.make(PreviewScenario(biometrics: .enabled))
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "5"
            await model.review()
            #expect(await host.waitFor { $0.button("Touch ID") != nil })
            #expect(await host.press("Touch ID"))
            #expect(await waitUntil { model.stage == .progress })
            #expect(await waitUntil { model.sealStage == .finalized })
            #expect(await host.waitFor { $0.hasFragment("Transfer complete") })
            #expect(await host.press("Done"))
        }

        @Test func keepAliveInfoButtonOpensTheExplanation() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = await sheet(model)
            defer { host.close() }
            let info = try #require(host.tree.elements.first { $0.label == "About keeping the account open" })
            #expect(info.press())
            await host.settle()
            #expect(!model.keepAliveExplanation.isEmpty)
        }

        @Test func lockedBalanceIsShownBesideTheAvailableAmount() async throws {
            let fixture = try await Fixture.make()
            let lockedRow = fixture.rows.first { ($0.locked.map { !$0.isZero } ?? false) && $0.transferable != nil }
            let row = try #require(lockedRow)
            let model = fixture.sendModel(asset: row.asset)
            let host = await sheet(model)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("locked") })
            #expect(host.tree.hasFragment("Available:"))
        }

        @Test func stepDotsNameTheCurrentStep() async throws {
            for current in 0..<3 {
                let host = CovM2Host(StepDots(current: current, count: 3), size: CGSize(width: 80, height: 20))
                defer { host.close() }
                await host.settle()
                #expect(host.tree.elements.contains { $0.label == "Step \(current + 1) of 3" })
            }
        }
    }
}
