import Foundation
import Observation
import WalletCore

/// The lock screen: password or Touch ID unlock, and the "Forgot password"
/// path that erases everything after a typed confirmation.
@MainActor
@Observable
final class LockModel {
    /// What the user must type before erasing.
    static let eraseConfirmationWord = "ERASE"

    @ObservationIgnored private let vault: any VaultServicing

    var password = ""
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    /// Incremented on every wrong password; drives the shake.
    private(set) var failedAttempts = 0
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")
    @ObservationIgnored private var hasLoaded = false
    /// True once this lock screen asked for Touch ID without a click.
    @ObservationIgnored private(set) var offeredTouchIDAutomatically = false
    /// Whether the lock screen was frontmost when the view last said.
    @ObservationIgnored private var isFrontmost = false

    var isShowingErase = false
    var eraseConfirmation = ""
    private(set) var isErasing = false
    private(set) var eraseError: String?

    init(vault: any VaultServicing) {
        self.vault = vault
    }

    var canUseBiometrics: Bool { biometrics == .enabled }
    var canUnlock: Bool { !password.isEmpty && !isWorking }
    var canErase: Bool { eraseConfirmation == Self.eraseConfirmationWord && !isErasing }

    func load() async {
        biometrics = await vault.biometricsAvailability()
        hasLoaded = true
    }

    /// Asks for Touch ID once per lock, as soon as the lock screen is in the
    /// key window of the active app: a Mac that wakes, or a window brought
    /// forward, opens with one touch. A dismissed prompt is not repeated;
    /// the button and the password stay. A new lock makes a new model.
    ///
    /// The view calls this on every change of focus, from a task it cancels
    /// at the next change. The offer is spent only when a prompt really
    /// starts: if the window lost focus, the task was cancelled or the erase
    /// sheet opened while Touch ID availability was loading, it is kept for
    /// the next time the lock screen is frontmost.
    func offerTouchIDIfFrontmost(_ isFrontmost: Bool) async {
        self.isFrontmost = isFrontmost
        guard isFrontmost, !offeredTouchIDAutomatically, !isShowingErase else { return }
        if !hasLoaded {
            await load()
            guard !Task.isCancelled, self.isFrontmost, !isShowingErase else { return }
        }
        guard canUseBiometrics, !isWorking, !offeredTouchIDAutomatically else { return }
        offeredTouchIDAutomatically = true
        await unlockWithBiometrics()
    }

    func unlockWithPassword() async {
        guard canUnlock else { return }
        await unlock(.password(password))
    }

    func unlockWithBiometrics() async {
        guard canUseBiometrics, !isWorking else { return }
        await unlock(.biometrics(reason: "unlock Fearless Wallet"))
    }

    private func unlock(_ approval: UserApproval) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await vault.unlock(approval)
            password = ""
        } catch WalletError.biometricsCancelled {
            // The user dismissed Touch ID; nothing to report.
        } catch {
            if case .password = approval {
                password = ""
                failedAttempts += 1
            }
            errorMessage = ErrorText.message(for: error)
        }
    }

    func beginErase() {
        eraseConfirmation = ""
        eraseError = nil
        isShowingErase = true
    }

    func cancelErase() {
        eraseConfirmation = ""
        isShowingErase = false
    }

    /// Deletes every wallet and setting of the engine. The vault then
    /// reports `.uninitialized` and the app returns to first launch.
    func eraseAll() async {
        guard canErase else { return }
        isErasing = true
        eraseError = nil
        defer { isErasing = false }
        do {
            try await vault.eraseAllData()
            eraseConfirmation = ""
            isShowingErase = false
        } catch {
            eraseError = ErrorText.message(for: error)
        }
    }
}
