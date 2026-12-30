import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The onboarding gallery screens rendered offscreen, checked through
/// their accessibility tree. Phrase words are never printed.
extension CovM2 {
    @MainActor
    @Suite struct CovM2OnboardingGalleryTests {
        @Test func welcomeOffersCreateAndImportAndOpensTheImportChoices() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingWelcome)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Your keys. Every chain. One Mac."))
            #expect(tree.hasFragment("Create a New Wallet"))
            #expect(tree.hasFragment("I Already Have a Wallet"))
            #expect(tree.hasFragment("Keys are encrypted and stay on this Mac"))
            #expect(!tree.hasFragment("Raw Seed"))

            #expect(await gallery.window.press("I Already Have a Wallet"))
            #expect(await gallery.window.waitFor { $0.hasFragment("Raw Seed") })
            let choices = gallery.tree
            #expect(choices.hasFragment("Recovery Phrase"))
            #expect(choices.hasFragment("JSON Backup File"))
            #expect(choices.hasFragment("Encrypted Wallet Backup"))
            #expect(choices.hasFragment("Watch-Only Address"))
            #expect(!choices.hasFragment("Create a New Wallet"))

            #expect(await gallery.window.press("Back"))
            #expect(await gallery.window.waitFor { $0.hasFragment("Create a New Wallet") })

            // Importing on first launch asks for the app password first.
            #expect(await gallery.window.press("I Already Have a Wallet"))
            #expect(await gallery.window.waitFor { $0.hasFragment("Watch-Only Address") })
            #expect(await gallery.window.press("Watch-Only Address"))
            let model = try #require(gallery.app.onboarding)
            #expect(await waitUntil { model.step == .password })
            #expect(model.path == .watchOnly)
            #expect(await gallery.window.waitFor { $0.hasFragment("Choose an App Password") })
            let password = gallery.tree
            #expect(password.hasFragment("Set up Fearless"))
            #expect(password.elements.contains { $0.label == "Step 1: App Password" && $0.value == "Current step" })
            #expect(password.elements.contains { $0.label == "Step 2: Watch-Only" && $0.value == "Not started" })
            #expect(password.elements.contains { $0.label == "Step 3: Your Wallet" && $0.value == "Not started" })
        }

        @Test func welcomeCreateGoesToThePasswordStep() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingWelcome)
            defer { gallery.close() }
            #expect(await gallery.window.press("Create a New Wallet"))
            let model = try #require(gallery.app.onboarding)
            #expect(await waitUntil { model.step == .password })
            #expect(model.path == .create)
            #expect(await gallery.window.waitFor { $0.hasFragment("Choose an App Password") })
            #expect(gallery.tree.elements.contains { $0.label == "Step 2: Recovery Phrase" })
            #expect(gallery.tree.elements.contains { $0.label == "Step 3: Check Your Backup" })
        }

        @Test func passwordStepShowsMismatchAndGuidance() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPassword)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Choose an App Password"))
            #expect(tree.hasFragment("The passwords do not match."))
            #expect(!tree.hasFragment("The passwords match."))
            #expect(tree.elements.contains { $0.label == "At least \(PasswordPolicy.minimumLength) characters" && $0.value == "Met" })
            let continueButton = try #require(tree.button("Continue"))
            #expect(!continueButton.enabled)
            #expect(tree.button("Back") != nil)

            // Matching passwords: the success line replaces the mismatch.
            model.passwordConfirmation = model.password
            #expect(await gallery.window.waitFor { $0.hasFragment("The passwords match.") })
            #expect(!gallery.tree.hasFragment("The passwords do not match."))
            #expect(gallery.tree.button("Continue")?.enabled == true)

            // A weak password leaves the guidance unmet and Continue disabled.
            model.password = "abc"
            model.passwordConfirmation = "abc"
            #expect(await gallery.window.waitFor { tree in
                tree.elements.contains { $0.label == "At least \(PasswordPolicy.minimumLength) characters" && $0.value == "Not met" }
            })
            #expect(gallery.tree.button("Continue")?.enabled == false)

            // Empty password: no match line at all.
            model.password = ""
            model.passwordConfirmation = ""
            #expect(await gallery.window.waitFor { !$0.hasFragment("The passwords match.") && !$0.hasFragment("do not match") })

            // Back returns to the welcome choice.
            #expect(await gallery.window.press("Back"))
            #expect(await waitUntil { model.step == .welcome })
        }

        @Test func touchIDStepSkipsToTheNewPhrase() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingTouchID)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Unlock with Touch ID"))
            #expect(tree.hasFragment("Your password still works"))
            #expect(tree.button("Not Now") != nil)
            #expect(tree.button("Enable Touch ID") != nil)
            // The side panel marks the password step done while Touch ID is offered.
            #expect(tree.elements.contains { $0.label == "Step 1: App Password" && $0.value == "Done" })

            #expect(await gallery.window.press("Not Now"))
            #expect(await waitUntil { model.step == .phraseReveal && !model.phrase.isEmpty })
            #expect(await gallery.window.waitFor { $0.hasFragment("Back Up Your New Wallet") })
            // The new phrase starts hidden: no word reaches the accessibility tree.
            #expect(gallery.tree.button("Reveal Phrase") != nil)
            #expect(!gallery.tree.elements.contains { $0.label.hasPrefix("Word 1") })
        }

        @Test func touchIDStepEnablesBiometrics() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingTouchID)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            #expect(await gallery.window.press("Enable Touch ID"))
            #expect(await waitUntil { model.step == .phraseReveal })
            #expect(model.biometrics == .enabled)
            #expect(model.password.isEmpty && model.passwordConfirmation.isEmpty)
        }

        @Test func phraseRevealShowsEveryWordAndHidesAgain() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseReveal)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Back Up Your New Wallet"))
            #expect(tree.has("12 words"))
            // Every word is exposed, numbered, once revealed (values not printed).
            let revealed = (1...12).allSatisfy { index in
                tree.elements.contains { $0.label == "Word \(index): \(model.phrase[index - 1])" }
            }
            #expect(revealed)
            #expect(tree.hasFragment("Never type these words into a website"))
            #expect(tree.button("Hide") != nil)
            #expect(tree.button("Use Encrypted Backup")?.enabled == true)
            #expect(tree.button("Back Up Later")?.enabled == true)
            #expect(tree.button("I Wrote It Down")?.enabled == true)

            #expect(await gallery.window.press("Hide"))
            #expect(await waitUntil { !model.isPhraseRevealed })
            #expect(await gallery.window.waitFor { $0.button("Reveal Phrase") != nil })
            #expect(!gallery.tree.elements.contains { $0.label.hasPrefix("Word 1") })
            let leaked = gallery.tree.elements.contains { element in model.phrase.contains { element.label.contains(": \($0)") } }
            #expect(!leaked)

            #expect(await gallery.window.press("Reveal Phrase"))
            #expect(await waitUntil { model.isPhraseRevealed })

            // Copy asks first.
            #expect(await gallery.window.press("Copy…"))

            #expect(await gallery.window.press("I Wrote It Down"))
            #expect(await waitUntil { model.step == .phraseVerify })
            #expect(await gallery.window.waitFor { $0.hasFragment("Check Your Backup") })
        }

        @Test func encryptedBackupOptionOpensTheExporterDuringSetup() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseReveal)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            #expect(await gallery.window.press("Use Encrypted Backup"))
            #expect(await waitUntil { model.step == .confirm })
            #expect(!model.isPhraseRevealed)
            await gallery.window.settle()
            gallery.close()
            let host = CovM2Host(OnboardingView(model: model))
            defer { host.close() }
            #expect(await host.press("Create Wallet and Back Up"))
            #expect(await waitUntil { model.step == .saveBackup })
            #expect(await host.waitFor { $0.button("Save Backup…") != nil })
            #expect(model.fileBackup != nil)
        }

        @Test func phraseRevealBackUpLaterGoesToConfirm() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseReveal)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            #expect(await gallery.window.press("Back Up Later"))
            #expect(await waitUntil { model.step == .confirm })
            #expect(!model.backupVerified)
            #expect(model.canFinish)
            // Reading the tree right after a step change into Confirm overflows SwiftUI's
            // accessibility resolution (lane report), so Confirm is read in a fresh window.
            await gallery.window.settle()
            gallery.close()
            let fresh = CovM2Host(OnboardingView(model: model))
            defer { fresh.close() }
            #expect(await fresh.waitFor { $0.hasFragment("Name Your Wallet") })
            let tree = fresh.tree
            #expect(tree.hasFragment("Settings → Wallets to save an encrypted backup or verify the recovery phrase."))
            #expect(tree.button("Create Wallet") != nil)
            #expect(tree.elements.contains { $0.label == "Step 4: Your Wallet" && $0.value == "Current step" })
        }

        @Test func phraseRevealLengthSwitchMakesA24WordPhrase() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseReveal)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            await model.setPhraseLength(.words24)
            let count = model.phrase.count
            #expect(count == 24)
            #expect(await gallery.window.waitFor { $0.has("24 words") })
            #expect(gallery.tree.button("Reveal Phrase") != nil, "a new phrase starts hidden")
        }

        @Test func phraseVerifyMarksTheWrongChoice() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseVerify)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let verification = try #require(model.verification)
            let tree = gallery.tree
            #expect(tree.hasFragment("Check Your Backup"))
            #expect(tree.elements.contains { $0.label == "Correct" })
            #expect(tree.elements.contains { $0.label == "Not the right word" })
            #expect(tree.hasFragment("One of the words is not right."))
            #expect(tree.button("Continue")?.enabled == false)
            for challenge in verification.challenges {
                #expect(tree.elements.contains { $0.label == "Which word is number \(challenge.position + 1)?" })
            }

            // Choosing every right word clears the mistake and enables Continue.
            for challenge in verification.challenges {
                verification.select(model.phrase[challenge.position], for: challenge.position)
            }
            #expect(verification.isComplete)
            #expect(await gallery.window.waitFor { !$0.hasFragment("One of the words is not right.") })
            #expect(gallery.tree.button("Continue")?.enabled == true)
            #expect(await gallery.window.press("Continue"))
            #expect(await waitUntil { model.step == .confirm })
            #expect(model.backupVerified)
            await gallery.window.settle()
            gallery.close()
            let fresh = CovM2Host(OnboardingView(model: model))
            defer { fresh.close() }
            #expect(await fresh.waitFor { $0.hasFragment("Name Your Wallet") })
            #expect(!fresh.tree.hasFragment("Settings → Wallets to save an encrypted backup or verify the recovery phrase."))
        }

        @Test func phraseVerifyChoosingAWordButtonSelectsIt() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseVerify)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let verification = try #require(model.verification)
            let last = try #require(verification.challenges.last)
            let right = model.phrase[last.position]
            // A distractor in another question can use the same word.
            let question = try #require(gallery.tree.elements.first { $0.label == "Which word is number \(last.position + 1)?" })
            let button = try #require(CovM2Tree(roots: [question.object]).buttons.first { $0.matches(right) })
            #expect(button.press())
            #expect(await waitUntil { verification.challenges.last?.selection == right })
            #expect(await gallery.window.press("Back"))
            #expect(await waitUntil { model.step == .phraseReveal })
        }

        @Test func phraseImportShowsTheMisspeltWordProblem() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingPhraseImport)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Enter Your Recovery Phrase"))
            #expect(tree.hasFragment("Stop any screen sharing or recording"))
            #expect(tree.hasFragment("of 12"))
            #expect(tree.button("Continue")?.enabled == false)
            #expect(!model.phraseEntry.isValid)
            #expect(tree.elements.contains { $0.label == "Step 1: Recovery Phrase" && $0.value == "Current step" })
            #expect(tree.hasFragment("Add Your First Wallet") == false)
        }

        @Test func jsonImportShowsTheDropZoneAndAcceptsAFile() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingJSONImport)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Import a JSON Backup"))
            #expect(tree.hasFragment("Drop a .json backup here"))
            #expect(tree.button("Choose File…") != nil)
            #expect(tree.hasFragment("This is not your app password."))
            #expect(tree.elements.contains { $0.label == "Backup file drop area" })
            #expect(tree.button("Continue")?.enabled == false)

            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covm2-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("backup.json")
            try Data("{\"encoded\":\"x\"}".utf8).write(to: file)
            model.loadJSON(from: file)
            #expect(model.jsonFileName == "backup.json")
            #expect(await gallery.window.waitFor { $0.elements.contains { $0.label == "Backup file backup.json" } })
            #expect(gallery.tree.button("Choose Another File…") != nil)
            model.jsonPassword = "file-password"
            #expect(await gallery.window.waitFor { $0.button("Continue")?.enabled == true })

            // A file that is not JSON is refused with a message.
            let bad = folder.appendingPathComponent("broken.json")
            try Data("not json".utf8).write(to: bad)
            model.loadJSON(from: bad)
            #expect(model.errorMessage == "That file is not a JSON backup.")
            #expect(await gallery.window.waitFor { $0.hasFragment("That file is not a JSON backup.") })

            // A missing file cannot be read.
            model.loadJSON(from: folder.appendingPathComponent("missing.json"))
            #expect(model.errorMessage == "The file could not be read.")
            #expect(await gallery.window.waitFor { $0.hasFragment("The file could not be read.") })
        }

        @Test func confirmStepNamesAndImportsTheWallet() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingConfirm)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let tree = gallery.tree
            #expect(tree.hasFragment("Name Your Wallet"))
            #expect(tree.elements.contains { $0.label == "Wallet name" })
            #expect(tree.button("Import Wallet") != nil)
            #expect(!tree.hasFragment("Settings → Wallets to save an encrypted backup or verify the recovery phrase."))
            #expect(model.addressPreview != nil)

            model.walletName = "   "
            #expect(await gallery.window.waitFor { $0.button("Import Wallet")?.enabled == false })
            model.walletName = "Imported"
            #expect(await gallery.window.waitFor { $0.button("Import Wallet")?.enabled == true })
            #expect(await gallery.window.press("Import Wallet"))
            #expect(await waitUntil { gallery.app.wallets.contains { $0.name == "Imported" } })
        }
    }
}
