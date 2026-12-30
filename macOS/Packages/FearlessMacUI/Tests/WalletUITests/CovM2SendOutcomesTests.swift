import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Send flow corners the gallery does not reach: how a transfer that ends
/// without a verdict is shown, entering amounts in the other unit, an
/// address that is not valid, and balances refreshed under an open form.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SendOutcomesTests {
        private static let size = CGSize(width: 540, height: 640)
        private let english = Locale(identifier: "en_US")

        /// The fixture's services with transfers that report `steps`, then end
        /// (with `error`, if any).
        private func scriptedModel(_ steps: [TransferProgress], error: (any Error)? = nil) async throws -> SendModel {
            let fixture = try await Fixture.make()
            let base = fixture.services
            let services = WalletServices(
                vault: base.vault,
                wallets: base.wallets,
                catalog: base.catalog,
                nodes: base.nodes,
                balances: base.balances,
                prices: base.prices,
                transfers: CovM2ScriptedTransfers(base: base.transfers, steps: steps, error: error),
                activity: base.activity
            )
            let model = SendModel(wallet: fixture.wallet, rows: fixture.rows, initialAssetID: PreviewCatalog.dot.id, fiat: .usd, services: services, locale: english, debounce: .zero)
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "5"
            await model.review()
            try #require(model.stage == .review)
            model.approvalPassword = PreviewWalletServices.samplePassword
            await model.approveWithPassword()
            #expect(model.stage == .progress)
            return model
        }

        private func stage(_ tree: CovM2Tree, _ title: String) -> String? {
            tree.elements.first { $0.label == title }?.value
        }

        // MARK: Outcomes

        @Test func updatesThatStopWithoutAVerdictLeaveTheTransferUnconfirmed() async throws {
            let explorer = try #require(URL(string: "https://explorer.example.org/tx/0xfeed"))
            let model = try await scriptedModel([.signed, .broadcast(hash: "0xfeedbeef00112233", explorerURL: explorer)])
            #expect(model.isOutcomeUnknown)
            #expect(model.unknownOutcomeReason == "The connection closed before the transfer was confirmed.")
            #expect(!model.didFail)

            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Sent. Confirmation pending") })
            let tree = host.tree
            #expect(tree.hasFragment("The connection closed before the transfer was confirmed. It may still go through."))
            #expect(stage(tree, "Signed on this Mac") == "Done")
            #expect(stage(tree, "Sent to the network") == "Done")
            #expect(stage(tree, "Included in a block") == "Not confirmed")
            #expect(stage(tree, "Final") == "Not confirmed")
            #expect(tree.button("Copy Hash") != nil)
            #expect(tree.elements.contains { $0.matches("Open Explorer") })
            #expect(tree.button("Done") != nil, "the transfer is over as far as this sheet goes")
            #expect(!tree.hasFragment("You can close this window."))
        }

        @Test func anErrorAfterSigningLeavesTheTransferUnconfirmed() async throws {
            let model = try await scriptedModel([.signed], error: CovM2Failure(text: "The node went away."))
            #expect(model.isOutcomeUnknown)
            #expect(model.unknownOutcomeReason == "The node went away.")
            #expect(model.failureReason == nil)

            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Sent. Confirmation pending") })
            #expect(host.tree.hasFragment("The node went away. It may still go through."))
            #expect(host.tree.button("Copy Hash") == nil, "no hash was reported")
        }

        @Test func anErrorBeforeSigningFailsTheTransfer() async throws {
            let model = try await scriptedModel([], error: CovM2Failure(text: "The signer refused the transfer."))
            #expect(model.didFail)
            #expect(model.failureReason == "The signer refused the transfer.")
            #expect(!model.isOutcomeUnknown)

            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("The transfer failed") })
            let tree = host.tree
            #expect(tree.hasFragment("The signer refused the transfer."))
            #expect(stage(tree, "Signed on this Mac") == "Not reached")
            #expect(stage(tree, "Final") == "Not reached")
            #expect(tree.button("Done") != nil)
        }

        // MARK: Amount units

        @Test func switchingUnitsConvertsWhatWasTyped() async throws {
            let fixture = try await Fixture.make()
            for (locale, fiatText) in [(english, "41.2"), (Locale(identifier: "de_DE"), "41,2")] {
                let model = fixture.sendModel(locale: locale)
                model.amountText = "10"
                model.toggleAmountUnit()
                #expect(model.amountUnit == .fiat)
                #expect(model.amountText == fiatText, "10 DOT at 4.12 USD, in the locale's notation")
                model.toggleAmountUnit()
                #expect(model.amountUnit == .asset)
                #expect(model.amountText == "10", "and back to the exact token amount")
            }
        }

        @Test func aFiatAmountThatIsNotANumberSaysWhichCurrency() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            model.toggleAmountUnit()
            model.amountText = "12 dollars"
            #expect(model.amountMessage?.text == "Enter an amount in USD.")
            #expect(await host.waitFor { $0.hasFragment("Enter an amount in USD.") })
            #expect(host.tree.elements.contains { $0.label == "Amount in USD" })
        }

        @Test func germanAmountsReadTheCommaAsTheDecimalSeparator() {
            let german = Locale(identifier: "de_DE")
            #expect(SendModel.decimal(from: "1.234,5", locale: german) == Decimal(string: "1234.5"))
            #expect(SendModel.decimal(from: "0,25", locale: german) == Decimal(string: "0.25"))
            #expect(SendModel.decimal(from: "1,2,3", locale: german) == nil)
            #expect(SendModel.decimal(from: "1,234.5", locale: english) == Decimal(string: "1234.5"))
        }

        // MARK: Recipient

        @Test func anAddressThatIsNotValidIsExplainedUnderTheField() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            model.recipientText = "definitely-not-an-address"
            await model.prepareNow()
            guard case .invalid(let reason) = model.recipientValidation else {
                Issue.record("the address should be invalid")
                return
            }
            #expect(model.recipientMessage?.text == reason)
            #expect(!model.isRecipientWrongNetwork)
            #expect(await host.waitFor { $0.hasFragment(reason) })
            #expect(!host.tree.elements.contains { $0.label == "Valid address" })
        }

        @Test func clearingTheRecipientForgetsItsCheck() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            #expect(await waitUntil { model.isRecipientValid })
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Valid address" } })

            model.recipientText = ""
            #expect(model.recipientValidation == .empty)
            #expect(!model.isValidatingRecipient)
            #expect(await host.waitFor { !$0.elements.contains { $0.label == "Valid address" } })
            #expect(host.tree.button("Continue")?.enabled == false)
        }

        // MARK: Assets and balances

        @Test func anAssetThatIsNotInTheListStartsOnTheFirstWithABalance() async throws {
            let fixture = try await Fixture.make()
            let model = SendModel(wallet: fixture.wallet, rows: fixture.rows, initialAssetID: AssetID.native(ChainID("no-such-chain")), fiat: .usd, services: fixture.services, locale: english, debounce: .zero)
            let first = try #require(fixture.rows.first { $0.hasBalance })
            #expect(model.assetID == first.id)
        }

        @Test func refreshedBalancesReplaceTheRowsAndKeepTheInput() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = CovM2Host(SendSheet(model: model) {}, size: Self.size)
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "3"
            #expect(await host.waitFor { $0.hasFragment("Available:") })

            var rows = fixture.rows
            let index = try #require(rows.firstIndex { $0.id == PreviewCatalog.dot.id })
            rows[index].balance = .failed("The balance could not be read.")
            model.updateRows(rows)
            #expect(model.selectedRow?.transferable == nil)
            #expect(await host.waitFor { !$0.hasFragment("Available:") })
            #expect(model.recipientText == PreviewSampleData.sampleRecipientPolkadot)
            #expect(model.amountText == "3")
        }

        @Test func keepAliveIsExplainedWithoutAKnownMinimum() async throws {
            let fixture = try await Fixture.make()
            var rows = fixture.rows
            let index = try #require(rows.firstIndex { $0.id == PreviewCatalog.dot.id })
            var asset = rows[index].asset
            asset.existentialDeposit = nil
            rows[index] = AssetRow(asset: asset, chain: rows[index].chain, balance: rows[index].balance, price: rows[index].price)
            let model = SendModel(wallet: fixture.wallet, rows: rows, initialAssetID: asset.id, fiat: .usd, services: fixture.services, locale: english, debounce: .zero)
            #expect(model.keepAliveExplanation == "Polkadot removes accounts whose balance falls below a minimum and burns what is left. With this on, a transfer that would do that is refused.")
            let withMinimum = fixture.sendModel()
            #expect(withMinimum.keepAliveExplanation.hasPrefix("Polkadot removes accounts that hold less than 1"))
        }
    }
}

/// Transfers whose progress the test scripts.
struct CovM2ScriptedTransfers: TransferServicing {
    let base: any TransferServicing
    let steps: [TransferProgress]
    let error: (any Error)?

    func validateRecipient(_ address: String, on chainID: ChainID) async -> RecipientValidation {
        await base.validateRecipient(address, on: chainID)
    }

    func prepare(_ request: TransferRequest) async -> TransferPreparation { await base.prepare(request) }

    func submit(_ request: TransferRequest, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        let steps = steps
        let error = error
        return AsyncThrowingStream { continuation in
            for step in steps { continuation.yield(step) }
            continuation.finish(throwing: error)
        }
    }
}
