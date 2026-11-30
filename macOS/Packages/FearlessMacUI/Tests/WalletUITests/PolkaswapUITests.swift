import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

@MainActor
@Suite struct PolkaswapUITests {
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
        func rejectQuotes(with error: WalletError) { quoteError = error }

        func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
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

    private func services(_ swap: SwapService, catalog: (any ChainCatalogServicing)? = nil) -> WalletServices {
        let preview = PreviewWalletServices.make(scenario: .init(latency: .none, biometrics: .enabled))
        return WalletServices(vault: preview.vault, wallets: preview.wallets, catalog: catalog ?? preview.catalog,
                              nodes: preview.nodes, balances: preview.balances, prices: preview.prices,
                              transfers: preview.transfers, activity: preview.activity, polkaswap: swap)
    }

    private func review(_ model: PolkaswapModel) async throws -> PolkaswapQuote {
        await model.loadAssets()
        try #require(await waitUntil { model.assets.count >= 2 })
        model.amountText = "1"
        model.requestQuote()
        try #require(await waitUntil { model.stage == .review })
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
        #expect(Set(PolkaswapAssetPicker.filtered(model.assets, matching: " usd ").map(\.id)) == [left.id, right.id])
        #expect(PolkaswapAssetPicker.filtered(model.assets, matching: right.id.uppercased()) == [right])
        #expect(PolkaswapAssetPicker.filtered(model.assets, matching: "dollar a") == [left])
        model.input = left
        model.output = right
        model.amountText = "1.1234567"
        #expect(model.request == nil)
        model.amountText = "1.123456"
        model.requestQuote()
        try #require(await waitUntil { model.stage == .review })
        let quote = try #require(model.quote)
        #expect(quote.request.input.id == left.id && quote.request.output.id == right.id)
        #expect(quote.request.amount.units == "1123456")
        #expect(quote.minimumOutput.decimals == 8 && quote.expectedOutput.units == "200000000")
        let window = CovM1Window(PolkaswapView(model: model, availableInput: nil, openExplorer: { _ in }))
        defer { window.close() }
        try #require(await window.waitFor("Review swap"))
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
        #expect(model.stage == .form)
        model.input = .xor
        model.output = .val
        #expect(model.pairIssue == nil && model.request != nil)
        await service.rejectQuotes(with: .unknown("No route for this pair and amount."))
        model.requestQuote()
        try #require(await waitUntil { model.error?.contains("No route") == true })
        #expect(model.stage == .form && model.quote == nil)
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
        #expect(model.stage == .form && model.quote == nil && model.password.isEmpty)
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
        #expect(PolkaswapAssetPicker.filtered(model.assets, matching: last.id) == [last])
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
        #expect(model.stage == .quoting)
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
        #expect(watch.stage == .review && !watch.canApprove(at: .now))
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
        let (app, _) = try await CovM1Make.startedApp(services: services(service))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let window = CovM1Window(MainView(app: app))
        defer { window.close() }
        try #require(await window.waitFor("Get quote"))
        try #require(await window.settle {
            model.whitelistState == .loaded && window.button("Refresh whitelist")?.enabled == true
        })
        #expect(await service.manualRefreshes == 0)
        try #require(await window.press("Refresh whitelist"))
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while await service.manualRefreshes == 0, ContinuousClock.now < deadline {
            await window.pump()
        }
        let refreshes = await service.manualRefreshes
        #expect(refreshes == 1)
        model.amountText = "1"
        try #require(await window.press("Get quote"))
        try #require(await window.waitFor("Review swap"))
        let snapshot = window.snapshot()
        #expect(snapshot.has("Minimum received") && snapshot.has("1.99 VAL"), "\(window.texts())")
        #expect(snapshot.has("Estimated fee") && snapshot.has("0.01 XOR"), "\(window.texts())")
        #expect(window.button("Approve swap")?.enabled == false)
        try #require(await window.press("Touch ID"))
        #expect(await window.waitFor("Swap confirmed"))
        #expect(window.contains("0xabcd"))
        try #require(await window.press("New swap"))
        #expect(await window.waitFor("Swap tokens"))
    }

    @Test func closingTheSwapPaneClearsTheReviewedPassword() async throws {
        let (app, _) = try await CovM1Make.startedApp(services: services(SwapService()))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let window = CovM1Window(MainView(app: app))
        _ = try await review(model)
        try #require(await window.waitFor("Review swap"))
        model.password = "typed"
        window.close()
        #expect(await waitUntil { model.password.isEmpty && model.quote == nil })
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
