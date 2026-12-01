import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Codex review 1, finding 13: the lock screen asks for Touch ID once per
/// lock, without a click, when its window is key. While it waited to learn
/// whether Touch ID is available the window could lose focus (or the erase
/// sheet open), and the offer was still spent.
extension Fix101UI {
    @MainActor
    @Suite struct LockOfferTests {
        /// A locked vault with Touch ID enabled, and an offer started while
        /// the lock screen is frontmost that waits for availability.
        private func offerInFlight() async -> (model: LockModel, vault: Fix101UIVault, offer: Task<Void, Never>) {
            let (_, _, vault) = Fix101UIServices.make(.locked)
            let model = LockModel(vault: vault)
            vault.availabilityGate.close()
            let offer = Task { await model.offerTouchIDIfFrontmost(true) }
            #expect(await waitUntil { vault.availabilityGate.waiting == 1 })
            return (model, vault, offer)
        }

        private func expectUnspent(_ model: LockModel, _ vault: Fix101UIVault, sourceLocation: SourceLocation = #_sourceLocation) async {
            #expect(!model.offeredTouchIDAutomatically, "the one automatic offer is still to come", sourceLocation: sourceLocation)
            #expect(vault.unlockAttempts == 0, "no Touch ID prompt was started", sourceLocation: sourceLocation)
            #expect(await vault.state() == .locked, sourceLocation: sourceLocation)
        }

        private func expectOfferedOnReturn(_ model: LockModel, _ vault: Fix101UIVault, sourceLocation: SourceLocation = #_sourceLocation) async {
            await model.offerTouchIDIfFrontmost(true)
            #expect(model.offeredTouchIDAutomatically, "back on the lock screen, Touch ID is asked for", sourceLocation: sourceLocation)
            #expect(vault.unlockAttempts == 1, sourceLocation: sourceLocation)
            #expect(await vault.state() == .unlocked, sourceLocation: sourceLocation)
        }

        @Test func switchingAwayWhileAvailabilityLoadsKeepsTheOffer() async {
            let (model, vault, offer) = await offerInFlight()
            // SwiftUI cancels the task keyed to window focus and runs it again for the new state.
            offer.cancel()
            await model.offerTouchIDIfFrontmost(false)
            vault.availabilityGate.open()
            await offer.value
            await expectUnspent(model, vault)
            await expectOfferedOnReturn(model, vault)
        }

        @Test func aCancelledOfferIsNotSpent() async {
            let (model, vault, offer) = await offerInFlight()
            offer.cancel()
            vault.availabilityGate.open()
            await offer.value
            await expectUnspent(model, vault)
            await expectOfferedOnReturn(model, vault)
        }

        @Test func anOfferForAWindowThatLostFocusIsNotSpent() async {
            let (model, vault, offer) = await offerInFlight()
            // The new focus state is reported before the earlier offer resumes.
            await model.offerTouchIDIfFrontmost(false)
            vault.availabilityGate.open()
            await offer.value
            await expectUnspent(model, vault)
            await expectOfferedOnReturn(model, vault)
        }

        @Test func theEraseSheetOpeningWhileAvailabilityLoadsKeepsTheOffer() async {
            let (model, vault, offer) = await offerInFlight()
            model.beginErase()
            vault.availabilityGate.open()
            await offer.value
            await expectUnspent(model, vault)

            model.cancelErase()
            await expectOfferedOnReturn(model, vault)
        }

        @Test func anUninterruptedOfferStillUnlocksOnce() async {
            let (model, vault, offer) = await offerInFlight()
            vault.availabilityGate.open()
            await offer.value
            #expect(model.offeredTouchIDAutomatically)
            #expect(vault.unlockAttempts == 1)
            #expect(await vault.state() == .unlocked)

            await vault.lock()
            await model.offerTouchIDIfFrontmost(true)
            #expect(vault.unlockAttempts == 1, "a lock screen offers once")
        }
    }
}
