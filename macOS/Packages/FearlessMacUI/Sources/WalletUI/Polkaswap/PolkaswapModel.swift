import DesignSystem
import Foundation
import Observation
import WalletCore

@MainActor
@Observable
final class PolkaswapModel {
    enum Stage {
        case form, review, approving, submitted
    }

    /// What the button under the form offers, or why it cannot offer a swap.
    enum Action: Equatable {
        case enterAmount, fixAmount, unavailablePair, quoting, retry, watchOnly, review
        /// The wallet holds less of this token than the swap and its fee take.
        case insufficient(String)
        case insufficientFee
    }

    /// How long a price stays on the form before it is asked for again.
    static let priceLife: TimeInterval = 30

    let wallet: Wallet
    private let services: WalletServices
    private let typingPause: Duration
    private let now: () -> Date
    private let onWhitelistUpdate: @MainActor () async -> Void
    private let onCompletion: @MainActor () async -> Void
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var active = true
    private(set) var assets: [PolkaswapAsset] = []
    private(set) var whitelistState = LoadState.idle

    // Choosing the token of the other side turns the pair around.
    var input: PolkaswapAsset = .xor {
        didSet {
            guard input != oldValue else { return }
            if output.id == input.id { output = oldValue }
            requestChanged()
        }
    }
    var output: PolkaswapAsset = .val {
        didSet {
            guard output != oldValue else { return }
            if input.id == output.id { input = oldValue }
            requestChanged()
        }
    }
    var amountText = "" { didSet { if amountText != oldValue { requestChanged() } } }
    var slippageBps: UInt16 = 50 { didSet { if slippageBps != oldValue { requestChanged() } } }
    var password = ""
    private(set) var stage: Stage = .form
    private(set) var quote: PolkaswapQuote?
    /// A price is on its way. An earlier one may still be on screen.
    private(set) var isQuoting = false
    @ObservationIgnored private var quotedAt = Date.distantPast
    /// The balance Max was pressed for, until the amount is edited.
    @ObservationIgnored private var maximum: TokenAmount?
    private(set) var error: String?
    /// Why the last approval was stopped before anything was signed. Shown until the
    /// next approval or until the user dismisses it.
    private(set) var earlierTransfer: EarlierTransferStop?
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")
    private(set) var progress: TransferProgress?
    private(set) var hash: String?
    private(set) var explorerURL: URL?

    init(wallet: Wallet, services: WalletServices, typingPause: Duration = .milliseconds(400), now: @escaping () -> Date = { Date() },
         onWhitelistUpdate: @escaping @MainActor () async -> Void = {}, onCompletion: @escaping @MainActor () async -> Void) {
        self.wallet = wallet
        self.services = services
        self.typingPause = typingPause
        self.now = now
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

    /// Asks for a price now: on the form, or again for a review whose price ran out.
    func requestQuote() { fetchQuote() }

    /// Keeps the price on the form current. The view calls it while it can be seen.
    func keepPriceCurrent() {
        guard stage == .form, !isQuoting, error == nil else { return }
        if quote == nil || now().timeIntervalSince(quotedAt) >= Self.priceLife { fetchQuote() }
    }

    private func fetchQuote(after pause: Duration = .zero, thenReview: Bool = false) {
        guard stage == .form || stage == .review, let request, let service = services.polkaswap else { return }
        operation?.cancel()
        password = ""
        error = nil
        isQuoting = true
        operation = Task {
            do {
                if pause > .zero { try await Task.sleep(for: pause) }
                try Task.checkCancellation()
                async let availability = services.vault.biometricsAvailability()
                let result = try await service.quote(request)
                let biometrics = await availability
                guard !Task.isCancelled else { return }
                isQuoting = false
                guard self.request == request else { return }
                guard result.request == request, result.expectedOutput.decimals == output.decimals,
                      result.minimumOutput.decimals == output.decimals, !result.minimumOutput.isZero,
                      result.minimumOutput <= result.expectedOutput, result.expiresAt > now() else {
                    throw WalletError.unknown("The quote could not be used. Request another quote.")
                }
                self.biometrics = biometrics
                quote = result
                quotedAt = now()
                if thenReview { stage = .review }
                leaveRoomForFee(result)
            } catch {
                guard !Task.isCancelled else { return }
                isQuoting = false
                if stage == .form {
                    // The price on screen can still be approved, so one missed refresh takes nothing away.
                    if let quote, quote.expiresAt > now() { return }
                    quote = nil
                }
                self.error = ErrorText.message(for: error)
            }
        }
    }

    // MARK: Amounts

    /// Spends the whole balance. XOR also pays the network fee, which is taken off as soon as it is known.
    func useMaximum(_ balance: TokenAmount) {
        setMaximum(balance, fee: quote?.networkFee)
    }

    private func setMaximum(_ balance: TokenAmount, fee: TokenAmount?) {
        let kept = input.assetID.isNative ? fee : nil
        amountText = Self.text(kept.map(balance.subtractingClamped) ?? balance)
        maximum = balance
    }

    private func leaveRoomForFee(_ quote: PolkaswapQuote) {
        guard stage == .form, let maximum, input.assetID.isNative,
              let spent = quote.request.amount.adding(quote.networkFee), spent > maximum else { return }
        setMaximum(maximum, fee: quote.networkFee)
    }

    /// Turns the pair around and goes on from the amount the last price returned.
    func flip() {
        let returned = quote?.expectedOutput
        input = output
        if let returned { amountText = Self.text(returned.shortened) }
    }

    private static func text(_ amount: TokenAmount) -> String {
        amount.plainString.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    /// - Parameters:
    ///   - balance: what the wallet can spend of the input token, nil while unknown.
    ///   - feeBalance: what it can spend of XOR, nil while unknown.
    func action(balance: TokenAmount?, feeBalance: TokenAmount?) -> Action {
        if amountText.allSatisfy(\.isWhitespace) { return .enterAmount }
        guard let amount = parsedAmount else {
            return TokenAmount(decimalString: amountText, decimals: input.decimals) == nil ? .fixAmount : .enterAmount
        }
        if pairIssue != nil { return .unavailablePair }
        if wallet.isWatchOnly { return .watchOnly }
        if let balance, amount > balance { return .insufficient(input.symbol) }
        guard let quote, quote.request == request else { return error == nil ? .quoting : .retry }
        // An unknown balance does not stop a swap here: the engine checks it again before it signs.
        if input.assetID.isNative {
            if let balance, let spent = amount.adding(quote.networkFee), spent > balance { return .insufficientFee }
        } else if let feeBalance, quote.networkFee > feeBalance {
            return .insufficientFee
        }
        return .review
    }

    // MARK: Review

    func review() {
        guard stage == .form, active, !wallet.isWatchOnly, let quote, quote.request == request else { return }
        guard quote.expiresAt > now() else { return fetchQuote() }
        // The price under review must not change until the user asks for another.
        operation?.cancel()
        isQuoting = false
        password = ""
        error = nil
        stage = .review
    }

    /// Back from the review to the form, with the same price.
    func editSwap() {
        guard stage == .review else { return }
        operation?.cancel()
        isQuoting = false
        password = ""
        error = nil
        stage = .form
    }

    func canApprove(at time: Date) -> Bool {
        guard active, stage == .review, !isQuoting, !wallet.isWatchOnly, let quote else { return false }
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
        guard canApprove(at: now()), let quote, let service = services.polkaswap else { return }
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
                    // The approved quote was for the moment before the stop. Review a new one.
                    clearQuote()
                    fetchQuote(thenReview: true)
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
        isQuoting = false
        password = ""
        quote = nil
        earlierTransfer = nil
    }

    private func requestChanged() {
        maximum = nil
        clearQuote()
        fetchQuote(after: typingPause)
    }

    private func clearQuote() {
        guard stage != .submitted else { return }
        operation?.cancel()
        isQuoting = false
        password = ""
        quote = nil
        error = nil
        stage = .form
    }
}
