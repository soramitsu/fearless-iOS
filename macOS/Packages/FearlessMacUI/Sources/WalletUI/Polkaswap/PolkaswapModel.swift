import DesignSystem
import Foundation
import Observation
import WalletCore

@MainActor
@Observable
final class PolkaswapModel {
    enum Stage {
        case form, quoting, review, approving, submitted
    }

    let wallet: Wallet
    private let services: WalletServices
    private let onCompletion: @MainActor () async -> Void
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var active = true

    var input: PolkaswapAsset = .xor {
        didSet {
            if output == input { output = oldValue }
            clearQuote()
        }
    }
    var output: PolkaswapAsset = .val { didSet { clearQuote() } }
    var amountText = "" { didSet { clearQuote() } }
    var slippageBps: UInt16 = 50 { didSet { clearQuote() } }
    var password = ""
    private(set) var stage: Stage = .form
    private(set) var quote: PolkaswapQuote?
    private(set) var error: String?
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")
    private(set) var progress: TransferProgress?
    private(set) var hash: String?
    private(set) var explorerURL: URL?

    init(wallet: Wallet, services: WalletServices, onCompletion: @escaping @MainActor () async -> Void) {
        self.wallet = wallet
        self.services = services
        self.onCompletion = onCompletion
    }

    var unavailableReason: String? {
        if wallet.account(for: .substrate) == nil { return "Select a wallet with a Substrate account to use Polkaswap on SORA 2." }
        if services.polkaswap == nil { return "Swaps are unavailable in this environment." }
        return nil
    }

    var request: PolkaswapRequest? {
        guard unavailableReason == nil, active, input != output,
              let amount = TokenAmount(decimalString: amountText, decimals: input.decimals), !amount.isZero
        else { return nil }
        return PolkaswapRequest(walletID: wallet.id, input: input, output: output, amount: amount, slippageBps: slippageBps)
    }

    func requestQuote() {
        guard stage != .approving, stage != .submitted, let request, let service = services.polkaswap else { return }
        clearQuote()
        stage = .quoting
        operation = Task {
            do {
                try Task.checkCancellation()
                async let availability = services.vault.biometricsAvailability()
                let result = try await service.quote(request)
                let biometrics = await availability
                guard !Task.isCancelled, self.request == request else { return }
                guard result.request == request, !result.minimumOutput.isZero,
                      result.minimumOutput <= result.expectedOutput, result.expiresAt > Date() else {
                    stage = .form
                    error = "The quote could not be used. Request another quote."
                    return
                }
                self.biometrics = biometrics
                quote = result
                stage = .review
            } catch {
                guard !Task.isCancelled else { return }
                stage = .form
                self.error = ErrorText.message(for: error)
            }
        }
    }

    func canApprove(at time: Date) -> Bool {
        guard active, stage == .review, !wallet.isWatchOnly, let quote else { return false }
        return quote.request == request && quote.expiresAt > time
    }

    func approveWithPassword() {
        guard !password.isEmpty else { return }
        approve(.password(password))
    }

    func approveWithBiometrics() {
        guard biometrics == .enabled else { return }
        approve(.biometrics(reason: "approve this Polkaswap trade"))
    }

    private func approve(_ approval: UserApproval) {
        guard canApprove(at: Date()), let quote, let service = services.polkaswap else { return }
        stage = .approving
        password = ""
        error = nil
        operation = Task {
            do {
                try Task.checkCancellation()
                let stream = try await service.submit(quote, approval: approval)
                guard !Task.isCancelled else { return }
                stage = .submitted
                do {
                    for try await event in stream {
                        guard !Task.isCancelled else { return }
                        progress = event
                        if case let .broadcast(hash, explorerURL) = event {
                            self.hash = hash
                            self.explorerURL = AddressFormat.webURL(explorerURL)
                        }
                        if isFinished { break }
                    }
                    guard !Task.isCancelled else { return }
                    if !isFinished { progress = .outcomeUnknown(reason: "The connection closed before SORA 2 confirmed the swap.") }
                } catch {
                    guard !Task.isCancelled else { return }
                    progress = .outcomeUnknown(reason: ErrorText.message(for: error))
                }
                await onCompletion()
            } catch {
                guard !Task.isCancelled else { return }
                stage = .review
                if (error as? WalletError) != .biometricsCancelled {
                    self.error = ErrorText.message(for: error)
                }
            }
        }
    }

    var isFinished: Bool {
        switch progress {
        case .finalized, .failed, .outcomeUnknown: true
        default: false
        }
    }

    func newSwap() {
        guard isFinished else { return }
        stage = .form
        progress = nil
        hash = nil
        explorerURL = nil
        amountText = ""
    }

    /// Drop unsubmitted approvals when navigating away, but continue watching a submitted swap.
    func leaveReview() {
        if stage != .submitted { clearQuote() }
    }

    /// The wallet was switched or locked. A delayed authorization must not outlive it.
    func invalidate() {
        active = false
        operation?.cancel()
        password = ""
        quote = nil
    }

    private func clearQuote() {
        guard stage != .submitted else { return }
        operation?.cancel()
        password = ""
        quote = nil
        error = nil
        stage = .form
    }
}
