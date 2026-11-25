import Foundation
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
