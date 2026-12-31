import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The send sheet in each gallery state, rendered offscreen and read back
/// through the accessibility tree.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SendGalleryTests {
        private static let sheetSize = CGSize(width: 540, height: 640)

        private func render(_ screen: GalleryScreen, scenario: PreviewScenario? = nil, hidden: Bool = false) async throws -> CovM2Gallery {
            try await CovM2Gallery.render(screen, scenario: scenario, size: Self.sheetSize) { settings in
                settings.balancesHidden = hidden
            }
        }

        @Test func emptyFormShowsEveryFieldAndWaitsForInput() async throws {
            let gallery = try await render(.sendForm)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Send"))
            #expect(tree.elements.contains { $0.label == "Step 1 of 3" })
            #expect(tree.hasFragment("From Main Wallet") || tree.hasFragment("From "))
            #expect(tree.elements.contains { $0.label == "Recipient address" })
            #expect(tree.elements.contains { $0.label == "Paste address" })
            #expect(tree.elements.contains { $0.label.hasPrefix("Amount in ") })
            #expect(tree.elements.contains { $0.label.hasPrefix("Amount unit: ") })
            #expect(tree.button("Max") != nil)
            #expect(tree.hasFragment("Keep my account open"))
            #expect(tree.elements.contains { $0.label == "About keeping the account open" })
            #expect(tree.hasFragment("Network fee"))
            #expect(tree.hasFragment("Available:"))
            #expect(tree.button("Cancel") != nil)
            #expect(tree.button("Continue")?.enabled == false)
            // Nothing was typed, so no field shows a problem yet.
            #expect(!tree.hasFragment("You can send at most"))
        }

        @Test func formIssueShowsTheWrongNetworkAndTheBalanceProblem() async throws {
            let gallery = try await render(.sendFormIssue)
            defer { gallery.close() }
            let tree = gallery.tree
            let model = try #require(Mirror(reflecting: gallery.host).descendant("sendModel") as? SendModel)
            #expect(model.isRecipientWrongNetwork)
            let recipientMessage = try #require(model.recipientMessage)
            #expect(tree.hasFragment(recipientMessage.text))
            #expect(tree.hasFragment("You can send at most"))
            #expect(tree.button("Continue")?.enabled == true)
            #expect(!tree.elements.contains { $0.label == "Valid address" })
        }

        @Test func reviewListsTheTransferAndNeedsThePassword() async throws {
            let gallery = try await render(.sendReview)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Review Transfer"))
            #expect(tree.elements.contains { $0.label == "Step 2 of 3" })
            #expect(tree.hasFragment("You send"))
            #expect(tree.hasFragment("25"))
            #expect(tree.hasFragment("To"))
            #expect(tree.hasFragment("Polkadot"))
            #expect(tree.hasFragment("Total"))
            #expect(tree.hasFragment("Kept open after the transfer"))
            #expect(tree.hasFragment("Transfers cannot be undone."))
            #expect(tree.elements.contains { $0.label == "App password" })
            #expect(tree.button("Send")?.enabled == false)
            #expect(tree.button("Back")?.enabled == true)
        }

        @Test func reviewBackReturnsToTheFilledForm() async throws {
            let gallery = try await render(.sendReview)
            defer { gallery.close() }
            #expect(await gallery.window.press("Back"))
            #expect(await gallery.window.waitFor { $0.elements.contains { $0.label == "Step 1 of 3" } })
            let tree = gallery.tree
            #expect(tree.elements.contains { $0.label == "Valid address" })
            #expect(tree.button("Continue")?.enabled == true)
            // Continue goes back to the review.
            #expect(await gallery.window.press("Continue"))
            #expect(await gallery.window.waitFor { $0.hasFragment("Review Transfer") })
        }

        @Test func reviewWithAWrongPasswordShowsTheError() async throws {
            let gallery = try await render(.sendReview)
            defer { gallery.close() }
            let sendTree = gallery.tree
            #expect(sendTree.button("Send")?.enabled == false)
            // Type a wrong password through the model the sheet observes.
            let sheetModel = try #require(Mirror(reflecting: gallery.host).descendant("sendModel") as? SendModel)
            sheetModel.approvalPassword = "not-the-password"
            #expect(await gallery.window.waitFor { $0.button("Send")?.enabled == true })
            #expect(await gallery.window.press("Send"))
            #expect(await waitUntil { sheetModel.approvalError != nil && !sheetModel.isSubmitting })
            #expect(sheetModel.stage == .review)
            let message = try #require(sheetModel.approvalError)
            #expect(await gallery.window.waitFor { $0.hasFragment(message) })
        }

        @Test func progressShowsTheStagesSoFar() async throws {
            let gallery = try await render(.sendProgress)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Transfer"))
            #expect(tree.elements.contains { $0.label == "Step 3 of 3" })
            #expect(tree.hasFragment("Waiting for a block…"))
            #expect(tree.elements.contains { $0.label == "Signed on this Mac" && $0.value == "Done" })
            #expect(tree.elements.contains { $0.label == "Sent to the network" && $0.value == "Done" })
            #expect(tree.elements.contains { $0.label == "Included in a block" && $0.value == "In progress" })
            #expect(tree.elements.contains { $0.label == "Final" && $0.value == "Waiting" })
            #expect(tree.hasFragment("You can close this window."))
            #expect(tree.button("Close") != nil)
            #expect(tree.hasFragment("Transaction"))
        }

        @Test func includedTransferWaitsForFinality() async throws {
            let gallery = try await render(.sendProgress, scenario: PreviewScenario(transferOutcome: .stallsAfterInclusion).instant())
            defer { gallery.close() }
            let model = try #require(Mirror(reflecting: gallery.host).descendant("sendModel") as? SendModel)
            #expect(await waitUntil { model.sealStage == .accepted })
            #expect(await gallery.window.waitFor { $0.hasFragment("In a block. Waiting for finality…") })
            #expect(gallery.tree.elements.contains { $0.label == "Final" && $0.value == "In progress" })
        }

        @Test func finalizedTransferIsComplete() async throws {
            let gallery = try await render(.sendFinalized)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.hasFragment("Transfer complete") })
            let tree = gallery.tree
            #expect(tree.elements.contains { $0.label == "Final" && $0.value == "Done" })
            #expect(tree.button("Done") != nil)
            #expect(!tree.hasFragment("You can close this window."))
            #expect(tree.hasFragment("Explorer"))
        }

        @Test func failedTransferExplainsWhyAndOffersTheHash() async throws {
            let gallery = try await render(.sendFailed)
            defer { gallery.close() }
            let model = try #require(Mirror(reflecting: gallery.host).descendant("sendModel") as? SendModel)
            #expect(await gallery.window.waitFor { $0.hasFragment("The transfer failed") })
            let tree = gallery.tree
            let reason = try #require(model.failureReason)
            #expect(tree.hasFragment(reason))
            #expect(tree.elements.contains { $0.label == "Final" && $0.value == "Not reached" })
            #expect(tree.hasFragment("Copy Hash"))
            #expect(tree.hasFragment("Open Explorer"))
            #expect(tree.button("Done") != nil)
        }

        @Test func unknownOutcomeWarnsBeforeSendingAgain() async throws {
            let gallery = try await render(.sendOutcomeUnknown)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.hasFragment("Sent. Confirmation pending") })
            let tree = gallery.tree
            #expect(tree.hasFragment("It may still go through."))
            #expect(tree.elements.contains { $0.label == "Final" && $0.value == "Not confirmed" })
            #expect(tree.hasFragment("Copy Hash"))
        }

        @Test func hiddenBalancesKeepTheAmountsOutOfThePicker() async throws {
            let gallery = try await render(.sendForm, hidden: true)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(!tree.hasFragment("available"))
            #expect(tree.hasFragment(" on "))
        }
    }
}
