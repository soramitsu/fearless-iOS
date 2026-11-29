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
        let events: [TransferProgress]
        private(set) var approvals: [UserApproval] = []

        init(quoteGate: CovM1Gate? = nil, approvalGate: CovM1Gate? = nil,
             events: [TransferProgress] = [.signed, .broadcast(hash: "0xabcd", explorerURL: nil), .included(blockHash: nil), .finalized]) {
            self.quoteGate = quoteGate
            self.approvalGate = approvalGate
            self.events = events
        }

        func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
            if let quoteGate { await quoteGate.wait() }
            return PolkaswapQuote(
                id: UUID(), request: request, expectedOutput: amount("2", 18), minimumOutput: amount("1.99", 18),
                networkFee: amount("0.01", 18), expiresAt: .now.addingTimeInterval(90)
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

    private func services(_ swap: SwapService) -> WalletServices {
        let preview = PreviewWalletServices.make(scenario: .init(latency: .none, biometrics: .enabled))
        return WalletServices(vault: preview.vault, wallets: preview.wallets, catalog: preview.catalog,
                              nodes: preview.nodes, balances: preview.balances, prices: preview.prices,
                              transfers: preview.transfers, activity: preview.activity, polkaswap: swap)
    }

    private func review(_ model: PolkaswapModel) async throws -> PolkaswapQuote {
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

    @Test func editingAQuoteInFlightDiscardsLateResult() async throws {
        let gate = CovM1Gate()
        let (app, _) = try await CovM1Make.startedApp(services: services(SwapService(quoteGate: gate)))
        let model = try #require(app.polkaswap)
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
        let (app, _) = try await CovM1Make.startedApp(services: services(SwapService()))
        app.section = .polkaswap
        let model = try #require(app.polkaswap)
        let window = CovM1Window(MainView(app: app))
        defer { window.close() }
        try #require(await window.waitFor("Swap tokens"))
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
