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
    private let onWhitelistUpdate: @MainActor () async -> Void
    private let onCompletion: @MainActor () async -> Void
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var active = true
    private(set) var assets: [PolkaswapAsset] = []
    private(set) var whitelistState = LoadState.idle

    var input: PolkaswapAsset = .xor {
        didSet {
            if output.id == input.id { output = oldValue }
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
    /// Why the last approval was stopped before anything was signed. Shown until the
    /// next approval or until the user dismisses it.
    private(set) var earlierTransfer: EarlierTransferStop?
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")
    private(set) var progress: TransferProgress?
    private(set) var hash: String?
    private(set) var explorerURL: URL?

    init(wallet: Wallet, services: WalletServices, onWhitelistUpdate: @escaping @MainActor () async -> Void = {},
         onCompletion: @escaping @MainActor () async -> Void) {
        self.wallet = wallet
        self.services = services
        self.onWhitelistUpdate = onWhitelistUpdate
        self.onCompletion = onCompletion
    }

    var unavailableReason: String? {
        if wallet.account(for: .substrate) == nil { return "Select a wallet with a Substrate account to use Polkaswap on SORA 2." }
        if services.polkaswap == nil { return "Swaps are unavailable in this environment." }
        return nil
    }

    func loadAssets(refresh: Bool = false) async {
        guard active, unavailableReason == nil, let service = services.polkaswap,
              whitelistState != .loading else { return }
        whitelistState = .loading
        // Only an approved offline list can populate the selectors while the public list refreshes.
        let cached = await service.cachedAssets()
        guard active, !Task.isCancelled else {
            whitelistState = .idle
            return
        }
        install(cached)
        do {
            let listed = try await service.assets(refresh: refresh)
            guard active, !Task.isCancelled else {
                whitelistState = .idle
                return
            }
            install(listed)
            whitelistState = .loaded
            await onWhitelistUpdate()
        } catch {
            guard active, !Task.isCancelled else {
                whitelistState = .idle
                return
            }
            whitelistState = .failed(ErrorText.message(for: error))
        }
    }

    private func install(_ listed: [PolkaswapAsset]) {
        let byID = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = byID.values.sorted {
            let order = $0.symbol.localizedStandardCompare($1.symbol)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        assets = sorted
        guard stage != .submitted else { return }
        guard let nextInput = byID[input.id] ?? byID[PolkaswapAsset.xor.id] ?? sorted.first,
              let nextOutput = [byID[output.id], byID[PolkaswapAsset.val.id]].compactMap({ $0 }).first(where: { $0.id != nextInput.id })
                ?? sorted.first(where: { $0.id != nextInput.id }) else {
            clearQuote()
            return
        }
        if nextInput != input { input = nextInput }
        if nextOutput != output { output = nextOutput }
    }

    var pairIssue: String? {
        if input.decimals == 0 || output.decimals == 0 {
            return "SORA 2 supports transfers of indivisible tokens. Polkaswap requires both tokens to have decimal places."
        }
        return nil
    }

    var parsedAmount: TokenAmount? {
        guard let amount = TokenAmount(decimalString: amountText, decimals: input.decimals), !amount.isZero else { return nil }
        return amount
    }

    var request: PolkaswapRequest? {
        guard unavailableReason == nil, pairIssue == nil, active, input.id != output.id,
              assets.contains(input), assets.contains(output), let amount = parsedAmount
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
                guard result.request == request, result.expectedOutput.decimals == output.decimals,
                      result.minimumOutput.decimals == output.decimals, !result.minimumOutput.isZero,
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
        earlierTransfer = nil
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
                if let stop = EarlierTransferStop(error) {
                    earlierTransfer = stop
                    stage = .form
                    // The approved quote was for the moment before the stop.
                    requestQuote()
                    return
                }
                stage = .review
                if (error as? WalletError) != .biometricsCancelled {
                    self.error = ErrorText.message(for: error)
                }
            }
        }
    }

    /// The swap's hash as a message the user can have read. The network accepted it.
    var sentReceipt: TransferReceipt? {
        if case .failed = progress { return nil }
        return hash.map { TransferReceipt(chainID: .soraMainnet, hash: $0, message: .sent) }
    }

    /// These messages were on a visible screen.
    func acknowledge(_ receipts: [TransferReceipt]) async {
        guard !receipts.isEmpty else { return }
        await services.transfers.acknowledge(receipts)
    }

    func dismissEarlierTransfer() { earlierTransfer = nil }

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
        install(assets)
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
        earlierTransfer = nil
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
