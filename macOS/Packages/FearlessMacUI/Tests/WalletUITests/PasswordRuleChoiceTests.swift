import Foundation
import Observation
import os
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Review L8: a recovery phrase whose Substrate `///password` earlier
/// Fearless browser extensions read differently offers each account on the
/// Confirm step, the current rule first and preselected.
@MainActor
@Suite("Password rule account choice")
struct PasswordRuleChoiceTests {
    /// "pässwörd ＦＷ" typed decomposed: NFKD, NFC and as typed all differ.
    private let decomposedPath = "//polkadot///pa\u{0308}sswo\u{0308}rd \u{FF26}\u{FF37}"

    private func importModel(path: String) async -> (OnboardingModel, WalletServices, Box<Wallet?>) {
        let services = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let finished = Box<Wallet?>(nil)
        let model = OnboardingModel(mode: .firstWallet, services: services) { finished.value = $0 }
        await model.choose(.importPhrase)
        model.derivation.substrateDerivationPath = path
        model.phraseEntry.setText(PreviewWalletServices.samplePhrase(.words12).joined(separator: " "), at: 0)
        await model.phraseEntry.revalidate()
        await model.continueImport()
        return (model, services, finished)
    }

    @Test func aPasswordReadDifferentlyOffersEachAccountCurrentRuleFirst() async throws {
        let (model, services, finished) = await importModel(path: decomposedPath)
        #expect(model.step == .confirm)
        #expect(model.accountChoices.map(\.passwordRule) == [.nfkd, .nfc, .asTyped])
        #expect(model.selectedPasswordRule == .nfkd)
        #expect(model.addressPreview == model.accountChoices[0].preview)
        #expect(Set(model.accountChoices.compactMap(\.preview.substrate)).count == 3)

        model.chooseAccount(.nfc)
        #expect(model.selectedPasswordRule == .nfc)
        #expect(model.addressPreview == model.accountChoices[1].preview)
        await model.finish()

        let wallet = try #require(finished.value)
        let backup = try await services.wallets.exportMnemonic(wallet.id, approval: .password(PreviewWalletServices.samplePassword))
        #expect(backup.options.substratePasswordRule == .nfc)
        #expect(backup.options.substrateDerivationPath.utf8.elementsEqual(decomposedPath.utf8), "the path stays byte for byte")
        #expect(backup.needsDerivationDetails)
        #expect(model.accountChoices.isEmpty, "finishing wipes the choices with the other secrets")
    }

    @Test func choosingAnAccountIsObserved() async {
        let (model, _, _) = await importModel(path: decomposedPath)
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = model.selectedPasswordRule } onChange: { changed.withLock { $0 = true } }
        model.chooseAccount(.asTyped)
        #expect(changed.withLock { $0 }, "the radio marks follow the choice")
        #expect(model.selectedPasswordRule == .asTyped)
    }

    @Test func backShowsTheCurrentAccountsPreviewAgain() async {
        let (model, _, _) = await importModel(path: decomposedPath)
        let current = model.accountChoices[0].preview
        model.chooseAccount(.nfc)
        #expect(model.addressPreview != current)
        model.back()
        #expect(model.livePreview == current, "the phrase step previews the options on screen")
    }

    @Test func theEarlierAccountCanBeAddedBesideTheCurrentOne() async throws {
        let (first, services, finished) = await importModel(path: decomposedPath)
        await first.finish()
        let current = try #require(finished.value)
        let second = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 1) { finished.value = $0 }
        await second.choose(.importPhrase)
        second.derivation.substrateDerivationPath = decomposedPath
        second.phraseEntry.setText(PreviewWalletServices.samplePhrase(.words12).joined(separator: " "), at: 0)
        await second.phraseEntry.revalidate()
        await second.continueImport()
        second.chooseAccount(.nfc)
        await second.finish()
        let earlier = try #require(finished.value)
        #expect(earlier.id != current.id)
        #expect(second.errorMessage == nil)
    }

    @Test func theCurrentAccountIsImportedWhenNothingIsChosen() async throws {
        let (model, services, finished) = await importModel(path: decomposedPath)
        await model.finish()
        let wallet = try #require(finished.value)
        let backup = try await services.wallets.exportMnemonic(wallet.id, approval: .password(PreviewWalletServices.samplePassword))
        #expect(backup.options.substratePasswordRule == .nfkd)
    }

    @Test func asciiPasswordsAndPathsWithoutAPasswordOfferNoChoice() async {
        for path in ["", "//polkadot", "//polkadot///ascii-only"] {
            let (model, _, _) = await importModel(path: path)
            #expect(model.step == .confirm)
            #expect(model.accountChoices.isEmpty, "\(path)")
            #expect(model.selectedPasswordRule == .nfkd)
        }
    }

    @Test func backAndChoosingAnotherFlowDropTheChoices() async {
        let (model, _, _) = await importModel(path: decomposedPath)
        #expect(!model.accountChoices.isEmpty)
        model.chooseAccount(.asTyped)
        model.back()
        #expect(model.step == .importPhrase)
        #expect(model.accountChoices.isEmpty)
        #expect(model.derivation.substratePasswordRule == .nfkd, "the choice never changes the options on screen")
        model.chooseAccount(.nfc)
        #expect(model.selectedPasswordRule == nil, "no choice outside the Confirm step")

        await model.continueImport()
        #expect(model.selectedPasswordRule == .nfkd, "confirming again starts from the current rule")
        model.wipeSecrets()
        #expect(model.accountChoices.isEmpty)
    }

    @Test func aRuleThatIsNotOfferedIsIgnored() async {
        // Precomposed input: as typed equals NFC, so only two accounts exist.
        let (model, _, _) = await importModel(path: "//polkadot///p\u{e4}ssw\u{f6}rd")
        #expect(model.accountChoices.map(\.passwordRule) == [.nfkd, .nfc])
        model.chooseAccount(.asTyped)
        #expect(model.selectedPasswordRule == .nfkd)
    }

    @Test func aCreatedWalletNeverAsks() async {
        let services = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let model = OnboardingModel(mode: .firstWallet, services: services) { _ in }
        await model.choose(.create)
        await model.backUpLater()
        #expect(model.step == .confirm)
        #expect(model.accountChoices.isEmpty)
    }

    @Test func derivationOptionsCompareTheRuleExactly() {
        let path = "//a///p\u{e4}ss"
        #expect(ExactDerivationOptions(.init(substrateDerivationPath: path)) != ExactDerivationOptions(.init(substrateDerivationPath: path, substratePasswordRule: .nfc)))
        #expect(ExactDerivationOptions(.init(substrateDerivationPath: path, substratePasswordRule: .nfc)) == ExactDerivationOptions(.init(substrateDerivationPath: path, substratePasswordRule: .nfc)))
    }
}
