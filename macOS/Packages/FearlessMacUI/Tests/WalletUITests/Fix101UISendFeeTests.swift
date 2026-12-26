import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Codex review 1, "Other unfinished behavior": Send looked the fee token up
/// in the asset picker's rows, which leave out assets hidden in Settings.
/// With ETH hidden, a USDC transfer reached Review with no fee shown and
/// could still be approved.
extension Fix101UI {
    @MainActor
    @Suite struct SendFeeTests {
        private let english = Locale(identifier: "en_US")
        private let usdc = PreviewCatalog.usdcEthereum
        private let eth = PreviewCatalog.eth

        /// A send of USDC on Ethereum from the savings wallet, with ETH
        /// left out of the picker as a hidden asset is.
        private func hiddenFeeTokenSend(
            preparing rewrite: @escaping @Sendable (TransferPreparation) -> TransferPreparation = { $0 }
        ) async throws -> SendModel {
            let fixture = try await Fixture.make(walletID: PreviewSampleData.savingsWalletID)
            let (services, _, _) = Fix101UIServices.make(preparing: rewrite)
            let rows = fixture.rows.filter { $0.id != eth.id }
            #expect(rows.contains { $0.id == usdc.id })
            let model = SendModel(wallet: fixture.wallet, rows: rows, initialAssetID: usdc.id, fiat: .usd, services: services, locale: english, debounce: .zero)
            model.recipientText = PreviewSampleData.sampleRecipientEVM
            model.amountText = "25"
            return model
        }

        @Test func hidingTheFeeTokenInSettingsKeepsTheFeeOnReview() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.portfolio.lastUpdated != nil })
            await app.selectWallet(PreviewSampleData.savingsWalletID)
            app.hideAsset(eth.id)
            app.presentSend(assetID: usdc.id)
            guard case .send(let send) = app.sheet else {
                Issue.record("the send sheet should be open")
                return
            }
            #expect(send.assetID == usdc.id)
            #expect(!send.rows.contains { $0.id == eth.id }, "the hidden asset is not offered for sending")

            send.recipientText = PreviewSampleData.sampleRecipientEVM
            send.amountText = "25"
            await send.review()
            #expect(send.stage == .review)
            #expect(send.feeAsset?.id == eth.id, "the fee token is known although it is hidden")
            #expect(send.feeText == Money.token(amount("0.0011", 18), symbol: "ETH", maximumFractionDigits: 8))
        }

        @Test func theReviewShowsTheFeeAndTotalOfAHiddenFeeToken() async throws {
            let model = try await hiddenFeeTokenSend()
            await model.review()
            #expect(model.stage == .review)

            let sheet = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 640))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.hasFragment("Network fee") })
            await sheet.settle()
            let tree = sheet.tree
            #expect(tree.hasFragment("0.0011 ETH"), "the fee is shown in its own token")
            #expect(!tree.elements.contains { $0.contains("Network fee") && $0.contains("—") }, "never a dash for the fee")
            #expect(tree.hasFragment("25 USDC + 0.0011 ETH"), "the total lists both")
            #expect(!tree.hasFragment("+ fee"))
        }

        @Test func aFeeShortfallNamesTheHiddenFeeToken() async throws {
            let model = try await hiddenFeeTokenSend { preparation in
                var short = preparation
                if let fee = preparation.fee { short.issues.append(.insufficientBalanceForFee(fee: fee.amount)) }
                return short
            }
            await model.prepareNow()
            #expect(model.amountMessage?.text == "Not enough ETH for the network fee of 0.0011 ETH.")
            #expect(!model.canReview)
        }

        @Test func aFeeInATokenNobodyKnowsCannotBeReviewedOrApproved() async throws {
            let stranger = AssetID(chainID: PreviewCatalog.ethereum.id, key: "erc20:0x00000000000000000000000000000000000000Fe")
            let model = try await hiddenFeeTokenSend { preparation in
                var odd = preparation
                odd.fee?.assetID = stranger
                return odd
            }
            await model.prepareNow()
            #expect(model.preparation?.canSubmit == true, "the engine has no objection")
            #expect(model.feeText == nil)
            #expect(!model.canReview, "but a fee that cannot be shown cannot be reviewed")
            #expect(model.generalMessages.count == 1, "and the form says why")

            await model.review()
            #expect(model.stage == .form)
            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(!model.canApproveWithPassword)
            await model.approveWithPassword()
            #expect(model.stage == .form, "nothing is submitted")
        }
    }
}
