import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

// One at a time: the tests share the main actor and several draw whole windows.
@MainActor
@Suite(.serialized) struct PolkaswapUITests {
    private actor SwapService: PolkaswapServicing {
        let quoteGate: CovM1Gate?
        let approvalGate: CovM1Gate?
        let approvalEntered = CovM1Gate()
        let approvalExited = CovM1Gate()
        let dexID: UInt32
        let onDiscovery: @Sendable () async -> Void
        private var cached = PolkaswapAsset.builtIns
        var whitelist: Result<[PolkaswapAsset], WalletError> = .success(PolkaswapAsset.builtIns)
        var quoteError: WalletError?
        let events: [TransferProgress]
        private(set) var approvals: [UserApproval] = []
        private(set) var manualRefreshes = 0
        private(set) var requests: [PolkaswapRequest] = []

        init(quoteGate: CovM1Gate? = nil, approvalGate: CovM1Gate? = nil, dexID: UInt32 = 0,
             onDiscovery: @escaping @Sendable () async -> Void = {},
             events: [TransferProgress] = [.signed, .broadcast(hash: "0xabcd", explorerURL: nil), .included(blockHash: nil), .finalized]) {
            self.dexID = dexID
            self.onDiscovery = onDiscovery
            self.quoteGate = quoteGate
            self.approvalGate = approvalGate
            self.events = events
        }

        func cachedAssets() async -> [PolkaswapAsset] { cached }

        func assets(refresh: Bool) async throws -> [PolkaswapAsset] {
            if refresh { manualRefreshes += 1 }
            await onDiscovery()
            let listed = try whitelist.get()
            cached = listed
            return listed
        }
        func setWhitelist(_ result: Result<[PolkaswapAsset], WalletError>) { whitelist = result }
        func seedCache(_ listed: [PolkaswapAsset]) { cached = listed }
        func rejectQuotes(with error: WalletError?) { quoteError = error }

        func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
            requests.append(request)
            if let quoteGate { await quoteGate.wait() }
            if let quoteError { throw quoteError }
            return PolkaswapQuote(
                id: UUID(), request: request, expectedOutput: amount("2", request.output.decimals),
                minimumOutput: amount(request.output.decimals >= 2 ? "1.99" : "1", request.output.decimals),
                networkFee: amount("0.01", 18), expiresAt: .now.addingTimeInterval(90), dexID: dexID
            )
        }

        func submit(_ quote: PolkaswapQuote, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
            await approvalEntered.open()
            if let approvalGate { await approvalGate.wait() }
            await approvalExited.open()
            try Task.checkCancellation()
            if case .password("bad") = approval { throw WalletError.wrongPassword }
            approvals.append(approval)
            return AsyncThrowingStream { continuation in
                for event in events { continuation.yield(event) }
                continuation.finish()
            }
        }
    }

    private actor TestCatalog: ChainCatalogServicing {
        private var items: [Asset]
        init(_ tokens: [PolkaswapAsset]) {
            items = tokens.map(Self.asset)
        }
        func replace(with tokens: [PolkaswapAsset]) { items = tokens.map(Self.asset) }
        func chains() async -> [Chain] { [PreviewCatalog.sora] }
        func assets() async -> [Asset] { items }

        nonisolated private static func asset(_ token: PolkaswapAsset) -> Asset {
            Asset(id: token.assetID, symbol: token.symbol, name: token.name, decimals: token.decimals,
                  kind: token.id == PolkaswapAsset.xor.id ? .native : .substrateAsset(id: token.id))
        }
    }

    private func token(_ byte: String, symbol: String, name: String, decimals: Int) throws -> PolkaswapAsset {
        try #require(PolkaswapAsset(id: "0x" + String(repeating: byte, count: 32),
                                   symbol: symbol, name: name, decimals: decimals))
    }

    private func services(_ swap: SwapService, catalog: (any ChainCatalogServicing)? = nil, funded: Bool = false) -> WalletServices {
        let preview = PreviewWalletServices.make(scenario: .init(latency: .none, biometrics: .enabled, swaps: funded))
        return WalletServices(vault: preview.vault, wallets: preview.wallets, catalog: catalog ?? preview.catalog,
                              nodes: preview.nodes, balances: preview.balances, prices: preview.prices,
                              transfers: preview.transfers, activity: preview.activity, polkaswap: swap)
    }

    private func review(_ model: PolkaswapModel) async throws -> PolkaswapQuote {
        await model.loadAssets()
        try #require(await waitUntil { model.assets.count >= 2 })
        model.amountText = "1"
        // A price follows the typing. Only the user's own step goes on to the review.
        try #require(await waitUntil { model.quote != nil })
        #expect(model.stage == .form)
        model.review()
        #expect(model.stage == (model.wallet.isWatchOnly ? .form : .review))
        return try #require(model.quote)
    }

    @Test func reviewRequiresExplicitApprovalAndShowsTransactionResult() async throws {
        let service = SwapService()
        let (app, _) = try await CovM1Make.startedApp(services: services(service))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let quote = try await review(model)
        #expect(quote.request.input == .xor && quote.request.output == .val)
        #expect(quote.request.slippageBps == 50)
        #expect(!model.canApprove(at: quote.expiresAt))
        #expect(await service.approvals.isEmpty)
        model.password = "bad"
        model.approveWithPassword()
        try #require(await waitUntil { model.error != nil })
        #expect(model.password.isEmpty)
        model.password = "approved"
        model.approveWithPassword()
        model.approveWithBiometrics()
        try #require(await waitUntil { model.isFinished })
        #expect(await service.approvals == [.password("approved")])
        #expect(model.progress == .finalized && model.hash == "0xabcd")
        model.newSwap()
        #expect(model.stage == .form && model.quote == nil && model.amountText.isEmpty)
    }

    @Test func duplicateSymbolsHaveDistinctSearchResultsAndExactReviewedUnits() async throws {
        let left = try token("ab", symbol: "USD", name: "Dollar A", decimals: 6)
        let right = try token("cd", symbol: "USD", name: "Dollar B", decimals: 8)
        let service = SwapService(dexID: 4)
        await service.setWhitelist(.success([.xor, left, right]))
        let (app, _) = try await CovM1Make.startedApp(services: services(service))
        let model = try #require(app.polkaswap)
        await model.loadAssets()
        #expect(Set(PolkaswapTokenList.filtered(model.assets, matching: " usd ").map(\.id)) == [left.id, right.id])
        #expect(PolkaswapTokenList.filtered(model.assets, matching: right.id.uppercased()) == [right])
        #expect(PolkaswapTokenList.filtered(model.assets, matching: "dollar a") == [left])
        model.input = left
        model.output = right
        model.amountText = "1.1234567"
        #expect(model.request == nil)
        model.amountText = "1.123456"
        try #require(await waitUntil { model.quote != nil })
        model.review()
        let quote = try #require(model.quote)
        #expect(quote.request.input.id == left.id && quote.request.output.id == right.id)
        #expect(quote.request.amount.units == "1123456")
        #expect(quote.minimumOutput.decimals == 8 && quote.expectedOutput.units == "200000000")
        let window = CovM1Window(PolkaswapView(model: model, openExplorer: { _ in }))
        defer { window.close() }
        try #require(await window.waitFor("Confirm swap"))
        #expect(window.contains(left.id) && window.contains(right.id))
        #expect(window.contains("DEX ID, 4"))
    }

    @Test func indivisibleAndUnroutedTokensHaveDistinctFeedback() async throws {
        let indivisible = try token("34", symbol: "UN", name: "Undivided", decimals: 0)
        let service = SwapService()
        await service.setWhitelist(.success([.xor, .val, indivisible]))
        let (app, _) = try await CovM1Make.startedApp(services: services(service))
        let model = try #require(app.polkaswap)
        await model.loadAssets()
        model.input = indivisible
        model.amountText = "1"
        #expect(model.assets.contains(indivisible) && model.parsedAmount?.units == "1")
        let picker = CovM1Window(PolkaswapAssetPicker(title: "You pay", selection: .constant(indivisible), assets: model.assets))
        defer { picker.close() }
        try #require(await picker.waitFor("Indivisible"))
        #expect(model.pairIssue?.contains("indivisible") == true && model.request == nil)
        model.requestQuote()
        #expect(!model.isQuoting && model.quote == nil && model.action(balance: nil, feeBalance: nil) == .unavailablePair)
        model.input = .xor
        model.output = .val
        #expect(model.pairIssue == nil && model.request != nil)
        await service.rejectQuotes(with: .unknown("No route for this pair and amount."))
        model.requestQuote()
        try #require(await waitUntil { model.error?.contains("No route") == true })
        #expect(model.stage == .form && model.quote == nil && model.action(balance: nil, feeBalance: nil) == .retry)
    }

    @Test func offlineWhitelistExcludesUnlistedCatalogTokensAndRemovalClearsReview() async throws {
        let cached = try token("ef", symbol: "SIX", name: "Six decimals", decimals: 6)
        let unlisted = try token("ee", symbol: "SIX", name: "Six decimals", decimals: 6)
        let catalog = TestCatalog([.xor, cached, unlisted])
        let service = SwapService()
        await service.seedCache([.xor, cached])
        await service.setWhitelist(.failure(.network("Temporarily offline")))
        let (app, _) = try await CovM1Make.startedApp(services: services(service, catalog: catalog))
        let model = try #require(app.polkaswap)
        await model.loadAssets()
        #expect(model.whitelistState.errorMessage?.contains("offline") == true)
        #expect(Set(model.assets) == [.xor, cached])
        try #require(await waitUntil { app.portfolio.catalogLoaded })
        #expect(app.portfolio.asset(unlisted.assetID) == nil)
        #expect(model.input == .xor && model.output == cached)
        _ = try await review(model)
        model.password = "typed"
        await service.setWhitelist(.success([.xor, .pswap]))
        // The wallet catalog still has both unlisted IDs. Neither may leak through after refresh.
        await catalog.replace(with: [.xor, .pswap, cached, unlisted])
        await model.loadAssets(refresh: true)
        #expect(model.stage == .form && model.quote?.request.output != cached && model.password.isEmpty)
        #expect(model.output == .pswap && !model.assets.contains(cached))
        #expect(app.portfolio.asset(PolkaswapAsset.pswap.assetID) != nil)
        #expect(app.portfolio.asset(cached.assetID) == nil && app.portfolio.asset(unlisted.assetID) == nil)
    }

    @Test func aLargeWhitelistRemainsSearchableThroughItsLastAsset() async throws {
        let tokens = try (0..<1000).map { index in
            try #require(PolkaswapAsset(id: "0x" + String(repeating: "0", count: 60) + String(format: "%04x", index),
                                       symbol: "T", name: "Token \(index)", decimals: 6))
        }
        let service = SwapService()
        await service.setWhitelist(.success(tokens))
        let (app, _) = try await CovM1Make.startedApp(services: services(service))
        let model = try #require(app.polkaswap)
        await model.loadAssets()
        #expect(model.assets.count == 1000)
        let last = try #require(tokens.last)
        #expect(PolkaswapTokenList.filtered(model.assets, matching: last.id) == [last])
    }

    @Test func portfolioShowsCachedBalancesWhileCheckingForNewTokens() async throws {
        let new = try token("be", symbol: "NEW", name: "New token", decimals: 6)
        let gate = CovM1Gate()
        let catalog = TestCatalog([.xor])
        let service = SwapService(onDiscovery: {
            await gate.wait()
            await catalog.replace(with: [.xor, new])
        })
        await service.setWhitelist(.success([.xor, new]))
        let injected = services(service, catalog: catalog)
        let wallet = try #require(try await injected.wallets.wallets().first)
        let store = PortfolioStore(services: injected)
        await store.refresh(wallet: wallet, fiat: .usd, includeTestnets: false)
        #expect(store.assets.map(\.id) == [PolkaswapAsset.xor.assetID])
        #expect(!store.isRefreshing && store.balances[PolkaswapAsset.xor.assetID]?.balance != nil)
        await gate.open()
        try #require(await waitUntil { store.asset(new.assetID) != nil && !store.isRefreshing })
        let row = try #require(store.rows(for: wallet).first { $0.id == new.assetID })
        #expect(row.soraCurrencyID == new.id && row.matches(new.id.uppercased()))
    }

    @Test func archivedSwapKeepsItsSymbolAndBothAssetIDs() async throws {
        let token = try token("de", symbol: "OLD", name: "Archived", decimals: 4)
        let item = ActivityItem(id: "historic", walletID: WalletID(), assetID: token.assetID, direction: .swap,
                                counterparty: nil, amount: amount("1", 4), fee: nil, timestamp: .now,
                                status: .success, hash: nil, explorerURL: nil, title: "OLD → VAL",
                                assetSymbol: token.symbol, swapOutputAssetID: PolkaswapAsset.val.assetID)
        let row = ActivityRow(item: item, asset: nil, chain: PreviewCatalog.sora)
        #expect(row.symbol == "OLD")
        let (app, _) = try await CovM1Make.unlockedApp()
        let window = CovM1Window(ActivityInspector(app: app, row: row))
        defer { window.close() }
        try #require(await window.waitFor("Output asset ID"))
        #expect(window.contains(token.id) && window.contains(PolkaswapAsset.val.id))
    }

    @Test func editingAQuoteInFlightDiscardsLateResult() async throws {
        let gate = CovM1Gate()
        let (app, _) = try await CovM1Make.startedApp(services: services(SwapService(quoteGate: gate)))
        let model = try #require(app.polkaswap)
        await model.loadAssets()
        try #require(await waitUntil { model.assets.count >= 2 })
        model.amountText = "1"
        model.requestQuote()
        #expect(model.isQuoting && model.quote == nil && model.action(balance: nil, feeBalance: nil) == .quoting)
        model.input = .val
        #expect(model.output == .xor)
        model.output = .pswap
        model.slippageBps = 100
        await gate.open()
        let quote = try await review(model)
        #expect(quote.request.input == .val && quote.request.output == .pswap && quote.request.slippageBps == 100)
        model.amountText = "0"
        #expect(model.quote == nil && model.request == nil && model.stage == .form)
        model.amountText = "0.0000000000000000001"
        #expect(model.request == nil)
    }

    @Test(arguments: [true, false]) func switchingOrLockingCancelsLateApproval(switching: Bool) async throws {
        let gate = CovM1Gate()
        let swap = SwapService(approvalGate: gate)
        let (app, _) = try await CovM1Make.startedApp(services: services(swap))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        _ = try await review(model)
        model.approveWithBiometrics()
        #expect(model.stage == .approving)
        await swap.approvalEntered.wait()
        if switching {
            await app.selectWallet(PreviewSampleData.savingsWalletID)
        } else {
            await app.handle(.locked)
        }
        await gate.open()
        await swap.approvalExited.wait()
        #expect(model.quote == nil && model.password.isEmpty)
        #expect(model.request == nil)
        #expect(await swap.approvals.isEmpty)
        #expect(app.polkaswap !== model)
    }

    @Test func navigationClearsApprovalAndWatchOnlyCanOnlyQuote() async throws {
        let swap = SwapService()
        let injected = services(swap)
        let (app, _) = try await CovM1Make.startedApp(services: injected)
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        _ = try await review(model)
        model.password = "typed"
        app.section = .activity
        #expect(model.stage == .form && model.password.isEmpty)
        var wallet = model.wallet
        wallet.origin = .watchOnly
        let watch = PolkaswapModel(wallet: wallet, services: injected) {}
        _ = try await review(watch)
        watch.password = "typed"
        watch.approveWithPassword()
        watch.approveWithBiometrics()
        #expect(watch.stage == .form && !watch.canApprove(at: .now) && watch.action(balance: nil, feeBalance: nil) == .watchOnly)
        #expect(await swap.approvals.isEmpty)
        wallet.accounts = []
        let noAccount = PolkaswapModel(wallet: wallet, services: injected) {}
        #expect(noAccount.unavailableReason?.contains("Substrate") == true)
    }

    @Test(arguments: [TransferProgress.failed(reason: "No liquidity"), .outcomeUnknown(reason: "Disconnected"), nil])
    func terminalOrInterruptedStreamDoesNotReportSuccess(_ terminal: TransferProgress?) async throws {
        let swap = SwapService(events: [.signed] + [terminal].compactMap { $0 })
        let (app, _) = try await CovM1Make.startedApp(services: services(swap))
        let model = try #require(app.polkaswap)
        _ = try await review(model)
        model.approveWithBiometrics()
        try #require(await waitUntil { model.isFinished })
        if let terminal { #expect(model.progress == terminal) }
        else if case .outcomeUnknown = model.progress {} else { Issue.record("A disconnected swap needs an unknown outcome") }
    }

    @Test func swapPaneReviewsAmountsThenFinalizesOnlyAfterApproval() async throws {
        let service = SwapService()
        let (app, _) = try await CovM1Make.startedApp(services: services(service, funded: true))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let window = CovM1Window(MainView(app: app))
        defer { window.close() }
        try #require(await window.waitFor("Enter an amount"))
        try #require(await window.settle { model.whitelistState == .loaded })
        #expect(window.button("Enter an amount")?.enabled == false)
        model.amountText = "1000000"
        try #require(await window.waitFor("Not enough XOR"))
        #expect(window.button("Not enough XOR")?.enabled == false)
        model.amountText = "1"
        try #require(await window.settle { window.button("Swap")?.enabled == true })
        #expect(model.stage == .form, "a price alone never opens the review")
        try #require(await window.press("Swap"))
        try #require(await window.waitFor("Confirm swap"))
        let snapshot = window.snapshot()
        #expect(snapshot.has("Minimum received") && snapshot.has("1.99 VAL"), "\(window.texts())")
        #expect(snapshot.has("Network fee") && snapshot.has("0.01 XOR"), "\(window.texts())")
        #expect(window.button("Confirm swap")?.enabled == false)
        #expect(await service.approvals.isEmpty)
        try #require(await window.press("Touch ID"))
        #expect(await window.waitFor("Swap confirmed"))
        #expect(window.contains("0xabcd"))
        try #require(await window.press("New swap"))
        #expect(await window.waitFor("Enter an amount"))
    }

    @Test func closingTheSwapPaneClearsTheReviewedPassword() async throws {
        let (app, _) = try await CovM1Make.startedApp(services: services(SwapService()))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let window = CovM1Window(MainView(app: app))
        _ = try await review(model)
        try #require(await window.waitFor("Confirm swap"))
        model.password = "typed"
        window.close()
        #expect(await waitUntil { model.password.isEmpty && model.quote == nil })
    }

    // MARK: The DEX form

    private final class Clock {
        var ahead: TimeInterval = 0
    }

    /// A model that asks for a price as soon as the typing stops.
    private func model(_ service: SwapService, typingPause: Duration = .milliseconds(1), clock: Clock = Clock()) async throws -> PolkaswapModel {
        let injected = services(service)
        let wallet = try #require(try await injected.wallets.wallets().first)
        let model = PolkaswapModel(wallet: wallet, services: injected, typingPause: typingPause, now: { Date().addingTimeInterval(clock.ahead) }) {}
        await model.loadAssets()
        return model
    }

    @Test func onePriceIsAskedForAfterTheTypingStops() async throws {
        let service = SwapService()
        let model = try await model(service, typingPause: .milliseconds(150))
        for text in ["1", "12", "12.", "12.5"] { model.amountText = text }
        #expect(model.isQuoting && model.quote == nil)
        try #require(await waitUntil { model.quote != nil })
        #expect(await service.requests.map(\.amount.units) == ["12500000000000000000"])
        model.slippageBps = 100
        #expect(model.quote == nil, "a price for other limits is never shown")
        try #require(await waitUntil { model.quote?.request.slippageBps == 100 })
        #expect(await service.requests.count == 2)
    }

    @Test func theButtonSaysWhatIsMissing() async throws {
        let service = SwapService()
        let model = try await model(service)
        let one = amount("1", 18), plenty = amount("5", 18)
        #expect(model.action(balance: plenty, feeBalance: plenty) == .enterAmount)
        model.amountText = "0"
        #expect(model.action(balance: plenty, feeBalance: plenty) == .enterAmount)
        model.amountText = "abc"
        #expect(model.action(balance: plenty, feeBalance: plenty) == .fixAmount)
        model.amountText = "1"
        #expect(model.action(balance: plenty, feeBalance: plenty) == .quoting)
        #expect(model.action(balance: amount("0.9", 18), feeBalance: plenty) == .insufficient("XOR"))
        try #require(await waitUntil { model.quote != nil })
        #expect(model.action(balance: plenty, feeBalance: plenty) == .review)
        #expect(model.action(balance: nil, feeBalance: nil) == .review, "the engine checks an unknown balance again")
        #expect(model.action(balance: one, feeBalance: one) == .insufficientFee, "XOR pays the amount and the fee")
        model.input = .pswap
        try #require(await waitUntil { model.quote != nil })
        #expect(model.action(balance: one, feeBalance: amount("0.01", 18)) == .review)
        #expect(model.action(balance: one, feeBalance: amount("0.009", 18)) == .insufficientFee)
    }

    @Test func maximumLeavesTheNetworkFeeInXORAndSpendsAllOfAnyOtherToken() async throws {
        let model = try await model(SwapService())
        let balance = amount("12.75", 18)
        model.useMaximum(balance)
        try #require(await waitUntil { model.quote?.request.amount == amount("12.74", 18) })
        #expect(model.parsedAmount == amount("12.74", 18))
        #expect(model.action(balance: balance, feeBalance: balance) == .review)
        model.input = .pswap
        model.useMaximum(balance)
        try #require(await waitUntil { model.quote != nil })
        #expect(model.parsedAmount == balance)
        // An edited amount is the user's own and stays as typed.
        model.input = .xor
        model.useMaximum(balance)
        model.amountText = "12.7"
        model.amountText = "12.75"
        try #require(await waitUntil { model.quote != nil })
        #expect(model.amountText == "12.75" && model.action(balance: balance, feeBalance: balance) == .insufficientFee)
    }

    @Test func flippingThePairGoesOnFromTheReturn() async throws {
        let model = try await model(SwapService())
        model.amountText = "1"
        try #require(await waitUntil { model.quote != nil })
        model.flip()
        #expect(model.input == .val && model.output == .xor && model.amountText == "2" && model.quote == nil)
        try #require(await waitUntil { model.quote?.request.input == .val })
        // Choosing the token of the other side turns the pair around too.
        model.output = .val
        #expect(model.input == .xor && model.output == .val)
        model.input = .pswap
        #expect(model.output == .val)
    }

    @Test func thePriceStaysCurrentOnTheFormAndFixedUnderReview() async throws {
        let service = SwapService(), clock = Clock()
        let model = try await model(service, clock: clock)
        model.amountText = "1"
        try #require(await waitUntil { model.quote != nil })
        let first = try #require(model.quote)
        model.keepPriceCurrent()
        #expect(!model.isQuoting)
        clock.ahead += PolkaswapModel.priceLife
        model.keepPriceCurrent()
        #expect(model.isQuoting && model.quote == first, "the earlier price stays until the next one is here")
        try #require(await waitUntil { !model.isQuoting })
        let second = try #require(model.quote)
        #expect(second.id != first.id)
        await service.rejectQuotes(with: .network("Offline"))
        clock.ahead += PolkaswapModel.priceLife
        model.keepPriceCurrent()
        try #require(await waitUntil { !model.isQuoting })
        // The double gives quotes 90 real seconds, and the clock is 60 ahead.
        clock.ahead = 0
        #expect(model.quote == second && model.error == nil, "one missed refresh takes no price away")
        model.review()
        clock.ahead = PolkaswapModel.priceLife + 1
        model.keepPriceCurrent()
        #expect(model.stage == .review && !model.isQuoting && model.quote == second)
        model.editSwap()
        #expect(model.stage == .form && model.quote == second && model.amountText == "1")
    }

    @Test func anExpiredReviewNeedsANewPriceAndItsApproval() async throws {
        let service = SwapService(), clock = Clock()
        let model = try await model(service, clock: clock)
        model.amountText = "1"
        try #require(await waitUntil { model.quote != nil })
        model.review()
        let old = try #require(model.quote)
        #expect(model.stage == .review)
        clock.ahead = 1_000
        model.password = "typed"
        model.approveWithPassword()
        #expect(model.stage == .review, "a price that ran out is never approved")
        clock.ahead = 0
        model.requestQuote()
        #expect(model.password.isEmpty)
        try #require(await waitUntil { model.quote?.id != old.id })
        #expect(model.stage == .review && model.canApprove(at: .now))
        // Going on from the form with an old price asks for a new one instead.
        model.editSwap()
        let current = try #require(model.quote)
        clock.ahead = 1_000
        model.review()
        #expect(model.stage == .form && model.isQuoting)
        clock.ahead = 0
        try #require(await waitUntil { model.quote?.id != current.id })
        #expect(model.stage == .form)
        #expect(await service.approvals.isEmpty)
    }

    @Test func theFiguresReadLikeADEX() throws {
        let eth = try token("ab", symbol: "ETH", name: "Ether", decimals: 18)
        let request = PolkaswapRequest(walletID: WalletID(), input: .val, output: eth, amount: amount("2.5", 18), slippageBps: 50)
        func quote(_ without: TokenAmount?, fees: [PolkaswapFee]? = nil, route: [String] = []) -> PolkaswapQuote {
            PolkaswapQuote(id: UUID(), request: request, expectedOutput: amount("0.00123456789", 18), minimumOutput: amount("0.0012", 18),
                           networkFee: amount("0.0007", 18), expiresAt: .now, outputWithoutImpact: without, liquidityFees: fees, route: route)
        }
        let known = quote(amount("0.002", 18), fees: [.init(asset: .val, amount: amount("0.015", 18)), .init(asset: .xor, amount: amount("0.00001", 18))],
                          route: [PolkaswapAsset.val.id, PolkaswapAsset.xor.id, eth.id])
        #expect(PolkaswapText.glance(known.expectedOutput, eth) == "0.001234 ETH", "cut, never rounded up")
        #expect(PolkaswapText.exact(known.expectedOutput, eth) == "0.00123456789 ETH")
        #expect(PolkaswapText.rate(known, inverted: false) == "1 VAL = 0.000493827 ETH")
        #expect(PolkaswapText.rate(known, inverted: true) == "1 ETH = 2,025 VAL")
        #expect(PolkaswapText.route(known, among: [.val, .xor, eth]) == "VAL → XOR → ETH")
        #expect(PolkaswapText.route(known, among: [.val, eth]).contains("0x020000"), "a token without a name shows its ID")
        #expect(PolkaswapText.fees(known) == "0.015 VAL + 0.00001 XOR")
        let impact = try #require(known.priceImpact)
        #expect(PolkaswapText.impact(impact) == "38.27%" && PriceImpactLevel(impact) == .severe)
        #expect(PriceImpactLevel(0.0099) == .low && PriceImpactLevel(0.01) == .high && PriceImpactLevel(0.05) == .severe)
        #expect(PolkaswapText.impact(0) == "< 0.01%")
        let unknown = quote(nil)
        #expect(unknown.priceImpact == nil && PolkaswapText.fees(unknown) == "—" && PolkaswapText.route(unknown, among: []) == "—")
        #expect(PolkaswapText.fees(quote(nil, fees: [])) == "None")
        #expect(quote(amount("0.001", 18)).priceImpact == 0, "a better price than expected is no loss")
    }

    @Test(arguments: [("0.01", 1), ("0.5", 50), ("5", 500), ("0", nil), ("5.01", nil), ("0.005", nil), ("", nil), ("x", nil)] as [(String, UInt16?)])
    func slippageAcceptsWhatTheEngineAccepts(_ text: String, _ expected: UInt16?) {
        #expect(SlippageSettings.basisPoints(text) == expected)
    }

    @Test func theTokenListPutsHeldTokensFirstAndCanBeRefreshed() async throws {
        let left = try token("ab", symbol: "USD", name: "Dollar A", decimals: 6)
        let right = try token("cd", symbol: "USD", name: "Dollar B", decimals: 8)
        let listed = [left, PolkaswapAsset.pswap, right, .val, .xor]
        #expect(PolkaswapTokenList.ordered(listed) { $0 == right } == [right, .xor, .val, .pswap, left])
        #expect(PolkaswapTokenList.best([left, right], for: "usd") == nil, "a shared symbol is never picked by Return")
        #expect(PolkaswapTokenList.best([.pswap, .xor], for: " xor ") == .xor)
        #expect(PolkaswapTokenList.best([left], for: "dollar a") == left)

        var refreshes = 0, chosen: PolkaswapAsset?
        let window = CovM1Window(PolkaswapTokenList(selection: .xor, assets: listed, balance: { $0 == right ? amount("3", 8) : nil },
                                                    listState: .failed("Polkaswap could not be reached."), refreshList: { refreshes += 1 }) { chosen = $0 },
                                 size: CGSize(width: 380, height: 460))
        defer { window.close() }
        try #require(await window.waitFor("5 tokens"))
        #expect(window.contains("Polkaswap could not be reached."))
        try #require(await window.press("Refresh whitelist"))
        #expect(refreshes == 1 && chosen == nil)
    }

    @Test func artworkIsFoundByAssetIDAndNeverBySymbol() throws {
        for asset in PreviewSwapTokens.listed { #expect(IconLibrary.polkaswapIcon(assetID: asset.id) != nil, "\(asset.symbol)") }
        let impostor = try token("ab", symbol: "XOR", name: "1M XOR", decimals: 18)
        #expect(IconLibrary.polkaswapIcon(assetID: impostor.id) == nil)
        #expect(IconLibrary.polkaswapIcon(assetID: PolkaswapAsset.xor.id.uppercased()) != nil)
    }

    @Test func activityResolvesSwapInputsOutsideTheTransferCatalog() async throws {
        let item = ActivityItem(id: "swap", walletID: WalletID(), assetID: PolkaswapAsset.val.assetID,
                                direction: .swap, counterparty: nil, amount: amount("1.5", 18), fee: nil, timestamp: .now,
                                status: .success, hash: nil, explorerURL: nil, title: "VAL → XOR")
        let row = ActivityRow(item: item, asset: nil, chain: PreviewCatalog.sora)
        #expect(row.symbol == "VAL" && row.typeName == "VAL → XOR")
        #expect(row.typeSymbol == "arrow.left.arrow.right")
        #expect(ActivityFilter(kind: .other).apply(to: [row]) == [row])
        #expect(ActivityFilter(kind: .received).apply(to: [row]).isEmpty)

        let (app, _) = try await CovM1Make.unlockedApp()
        let unresolved = CovM1Window(VStack { ActivityContextMenu(app: app, row: row) })
        defer { unresolved.close() }
        await unresolved.pump()
        #expect(unresolved.snapshot().button("Send VAL…") == nil)
        let token = Asset(id: PolkaswapAsset.val.assetID, symbol: "VAL", name: "Validator Token", decimals: 18,
                          kind: .substrateAsset(id: "0x020004" + String(repeating: "00", count: 29)))
        let resolved = ActivityRow(item: item, asset: token, chain: PreviewCatalog.sora)
        let menu = CovM1Window(VStack { ActivityContextMenu(app: app, row: resolved) })
        defer { menu.close() }
        await menu.pump()
        #expect(menu.snapshot().button("Send VAL…")?.enabled == true)
    }
}
