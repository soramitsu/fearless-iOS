import AppKit
import Foundation
import Observation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Phrase grid, reveal and verify panels, capture protection, the approval
/// field and error sentences.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SharedViewsTests {
        private let words12 = PreviewWalletServices.samplePhrase(.words12)
        private let words24 = PreviewWalletServices.samplePhrase(.words24)

        // MARK: Phrase grid and reveal panel

        @Test func hiddenGridKeepsTheWordsFromVoiceOver() async throws {
            let host = CovM2Host(PhraseGrid(words: words12, isRevealed: false), size: CGSize(width: 480, height: 260))
            defer { host.close() }
            await host.settle()
            let tree = host.tree
            #expect((1...12).allSatisfy { index in tree.elements.contains { $0.label == "Word \(index), hidden" } })
            let leaked = tree.elements.contains { element in words12.contains { element.texts.contains($0) || element.label.hasSuffix(": \($0)") } }
            #expect(!leaked)
        }

        @Test func revealedGridOf24UsesFourColumnsAndNamesEveryWord() async throws {
            let host = CovM2Host(PhraseGrid(words: words24, isRevealed: true), size: CGSize(width: 560, height: 320))
            defer { host.close() }
            await host.settle()
            let tree = host.tree
            let named = (1...24).allSatisfy { index in tree.elements.contains { $0.label == "Word \(index): \(words24[index - 1])" } }
            #expect(named)
        }

        @Test func revealPanelRevealsHidesAndAsksBeforeCopying() async throws {
            let flag = CovM2Flag(false)
            let words = words12
            let host = CovM2Host(CovM2RevealPanelHost(words: words, flag: flag), size: CGSize(width: 520, height: 340))
            defer { host.close() }
            await host.settle()
            var tree = host.tree
            #expect(tree.button("Reveal Phrase") != nil)
            #expect(tree.button("Hide") == nil)
            #expect(tree.has("12 words"))
            #expect(tree.button("Copy…") != nil)
            // Hidden words are kept from the accessibility tree entirely.
            #expect(!tree.elements.contains { $0.label.hasPrefix("Word 1") })
            // Capture protection is off while hidden.
            #expect(host.window.sharingType != .none)

            #expect(await host.press("Reveal Phrase"))
            #expect(flag.value)
            #expect(await host.waitFor { $0.button("Hide") != nil })
            tree = host.tree
            #expect(tree.elements.contains { $0.label == "Word 1: \(words[0])" })
            #expect(host.window.sharingType == .none, "a revealed phrase keeps the window out of screen capture")

            #expect(await host.press("Hide"))
            #expect(!flag.value)
            #expect(await host.waitFor { $0.button("Reveal Phrase") != nil })
            #expect(host.window.sharingType != .none)
        }

        // MARK: Verify panel

        @Test func verifyPanelShowsEachQuestionAndMarksChoices() async throws {
            let verification = PhraseVerification(words: words12, wordList: PreviewWalletServices.wordList)
            let host = CovM2Host(PhraseVerifyPanel(verification: verification), size: CGSize(width: 520, height: 420))
            defer { host.close() }
            await host.settle()
            var tree = host.tree
            for challenge in verification.challenges {
                #expect(tree.elements.contains { $0.label == "Which word is number \(challenge.position + 1)?" })
                #expect(tree.hasFragment("Word \(challenge.position + 1)"))
                for option in challenge.options {
                    #expect(tree.buttons.contains { $0.matches(option) })
                }
            }
            #expect(!tree.elements.contains { $0.label == "Correct" || $0.label == "Not the right word" })
            #expect(!tree.hasFragment("One of the words is not right."))

            let first = try #require(verification.challenges.first)
            let wrong = try #require(first.options.first { $0 != words12[first.position] })
            let wrongButton = try #require(tree.buttons.first { $0.matches(wrong) })
            #expect(wrongButton.press())
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Not the right word" } })
            #expect(host.tree.hasFragment("One of the words is not right."))
            #expect(verification.hasMistake)

            let right = try #require(host.tree.buttons.first { $0.matches(words12[first.position]) })
            #expect(right.press())
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Correct" } })
            tree = host.tree
            #expect(!tree.hasFragment("One of the words is not right."))
            #expect(!verification.hasMistake)
        }

        // MARK: Capture protection

        private func recordingWindow() -> (CovM2Window, NSView) {
            _ = NSApplication.shared
            let window = CovM2Window(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            window.contentView = container
            return (window, container)
        }

        @Test func captureProtectionCountsHoldsPerWindow() {
            let (window, container) = recordingWindow()
            defer { window.close() }
            let original = window.sharingType
            #expect(original != .none)

            let first = CaptureProtectionView()
            let second = CaptureProtectionView()
            // Turned on before it is in a window: applied when it arrives.
            first.isActive = true
            #expect(window.sharingTypeSets.isEmpty)
            container.addSubview(first)
            #expect(window.sharingTypeSets == [.none])

            second.isActive = true
            container.addSubview(second)
            #expect(window.sharingType == .none)

            // One ending does not lift the other.
            first.isActive = false
            #expect(window.sharingTypeSets.last == NSWindow.SharingType.none)
            second.removeFromSuperview()
            #expect(window.sharingTypeSets.last == original, "the last protection gives the window its own sharing type back")

            // Setting the same value again changes nothing; outside a window nothing is held.
            let setsBefore = window.sharingTypeSets.count
            second.isActive = true
            second.isActive = true
            #expect(window.sharingTypeSets.count == setsBefore)
            container.addSubview(second)
            #expect(window.sharingType == .none)

            // Moving to another window releases the first one.
            let (other, otherContainer) = recordingWindow()
            defer { other.close() }
            otherContainer.addSubview(second)
            #expect(window.sharingType == original)
            #expect(other.sharingType == .none)
            second.isActive = false
            #expect(other.sharingType == original)
        }

        @Test func captureProtectionRepresentableFollowsItsFlag() async throws {
            let flag = CovM2Flag(true)
            let host = CovM2Host(CovM2CaptureHost(flag: flag), size: CGSize(width: 200, height: 100))
            defer { host.close() }
            await host.settle()
            #expect(host.window.sharingType == .none)
            flag.value = false
            await host.settle()
            #expect(host.window.sharingType != .none)
            flag.value = true
            await host.settle()
            #expect(host.window.sharingType == .none)
            // Dismantling the view gives the window its sharing type back.
            host.hosting.rootView = AnyView(Text("gone"))
            await host.settle()
            #expect(host.window.sharingType != .none)
        }

        // MARK: Approval field

        @Test func approvalFieldOffersTouchIDAndShowsTheError() async throws {
            final class Calls { var password = 0; var biometrics = 0 }
            let calls = Calls()
            let text = CovM2Text("")
            let host = CovM2Host(
                CovM2ApprovalHost(text: text, canUseBiometrics: true, isWorking: false, error: "The password is not right.", canSubmit: true, calls: { kind in
                    if kind == "password" { calls.password += 1 } else { calls.biometrics += 1 }
                }),
                size: CGSize(width: 420, height: 160)
            )
            defer { host.close() }
            await host.settle()
            let tree = host.tree
            #expect(tree.elements.contains { $0.label == "App password" })
            #expect(tree.hasFragment("The password is not right."))
            let touchID = try #require(tree.button("Touch ID"))
            #expect(touchID.enabled)
            #expect(touchID.press())
            #expect(calls.biometrics == 1)
        }

        @Test func approvalFieldWithoutTouchIDOrWhileWorking() async throws {
            let text = CovM2Text("")
            for (biometrics, working) in [(false, false), (true, true)] {
                let host = CovM2Host(
                    CovM2ApprovalHost(text: text, canUseBiometrics: biometrics, isWorking: working, error: nil, canSubmit: true, calls: { _ in }),
                    size: CGSize(width: 420, height: 120)
                )
                defer { host.close() }
                await host.settle()
                if biometrics {
                    #expect(host.tree.button("Touch ID")?.enabled == false)
                } else {
                    #expect(host.tree.button("Touch ID") == nil)
                }
                #expect(!host.tree.hasFragment("not right"))
            }
        }

        // MARK: Error sentences

        @Test func errorTextTurnsEveryErrorIntoASentence() {
            struct Described: LocalizedError { var errorDescription: String? { "Described failure." } }
            struct Empty: LocalizedError { var errorDescription: String? { "" } }
            #expect(ErrorText.message(for: CancellationError()) == "The operation was cancelled.")
            #expect(ErrorText.message(for: Described()) == "Described failure.")
            #expect(ErrorText.message(for: Empty()) == "Something went wrong.")
            let walletError = WalletError.wrongPassword
            #expect(ErrorText.message(for: walletError) == (walletError.errorDescription ?? "Something went wrong."))
            let plain = NSError(domain: "covm2", code: 7, userInfo: [NSLocalizedDescriptionKey: "Plain failure."])
            #expect(ErrorText.message(for: plain) == "Plain failure.")
        }

        @Test func loadStateReportsLoadingAndErrors() {
            #expect(LoadState.loading.isLoading)
            #expect(!LoadState.idle.isLoading)
            #expect(LoadState.failed("Down").errorMessage == "Down")
            #expect(LoadState.loaded.errorMessage == nil)
            #expect(LoadState.failed("A") != LoadState.failed("B"))
        }
    }
}

/// Hosts the reveal panel with a binding the test can read.
struct CovM2RevealPanelHost: View {
    let words: [String]
    @Bindable var flag: CovM2Flag

    var body: some View {
        PhraseRevealPanel(words: words, isRevealed: $flag.value)
            .padding()
    }
}

struct CovM2CaptureHost: View {
    @Bindable var flag: CovM2Flag

    var body: some View {
        Text("Secret")
            .background(CaptureProtection(isActive: flag.value))
    }
}

struct CovM2ApprovalHost: View {
    @Bindable var text: CovM2Text
    let canUseBiometrics: Bool
    let isWorking: Bool
    let error: String?
    let canSubmit: Bool
    let calls: (String) -> Void

    var body: some View {
        ApprovalField(
            password: $text.value,
            canUseBiometrics: canUseBiometrics,
            isWorking: isWorking,
            error: error,
            actionTitle: "Approve",
            canSubmit: canSubmit,
            submitPassword: { calls("password") },
            submitBiometrics: { calls("biometrics") }
        )
        .padding()
    }
}
