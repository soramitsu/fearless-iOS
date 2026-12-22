import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import SolanaConnect
@testable import WalletPreviewSupport
@testable import WalletUI

/// A message about an earlier payment counts as told once the user could read it, and
/// only then may the account pay again.
extension CovM2 {
    @MainActor
    @Suite("Earlier transfers") struct EarlierTransferTests {
        private let earlier = "0x" + String(repeating: "ab", count: 32)
        private let hidden = [ScreenState(appIsActive: false), ScreenState(screenIsLocked: true),
                              ScreenState(windowIsVisible: false), ScreenState(messageIsShown: false)]

        // MARK: What counts as read

        @Test func aMessageIsReadableOnlyOnAnUnlockedScreenInAVisibleWindowOfTheActiveApp() {
            for bits in 0..<16 {
                let state = ScreenState(appIsActive: bits & 1 != 0, screenIsLocked: bits & 2 != 0,
                                        windowIsVisible: bits & 4 != 0, messageIsShown: bits & 8 != 0)
                #expect(state.isReadable == (bits == 0b1101), "\(state)")
            }
        }

        /// This process is not the active app and its windows are offscreen.
        @Test func aWindowNobodySeesIsNotReadable() {
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
            #expect(!ScreenState.current(of: view).isReadable, "no window")
            let window = CovM2Window(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 200), styleMask: [.titled],
                                     backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView?.addSubview(view)
            let state = ScreenState.current(of: view)
            #expect(!state.windowIsVisible && !state.isReadable)
            #expect(state.messageIsShown, "the view itself is laid out in full")
        }

        @Test func aMessageScrolledOutOfViewIsNotShown() {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            let document = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 1000))
            scroll.documentView = document
            let window = CovM2Window(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 100), styleMask: [.borderless],
                                     backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = scroll
            func shown(y: CGFloat, height: CGFloat, scrolledTo offset: CGFloat) -> Bool {
                let view = NSView(frame: NSRect(x: 0, y: y, width: 100, height: height))
                document.addSubview(view)
                defer { view.removeFromSuperview() }
                scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                return ScreenState.isShown(view)
            }
            #expect(shown(y: 500, height: 40, scrolledTo: 480))
            #expect(!shown(y: 500, height: 40, scrolledTo: 0), "below")
            #expect(!shown(y: 500, height: 40, scrolledTo: 520), "cut in half")
            #expect(!shown(y: 500, height: 40, scrolledTo: 800), "above")
            #expect(shown(y: 300, height: 400, scrolledTo: 450), "taller than the room, and it fills the room")
            #expect(!shown(y: 300, height: 400, scrolledTo: 250), "taller than the room, half of it")
            #expect(!shown(y: 500, height: 0, scrolledTo: 480), "not laid out")
        }

        @Test func aMessageIsReadOnceWhenItBecomesReadable() async {
            let screen = TestScreen()
            var reads: [String] = []
            let view = ReadProbeView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
            view.screenState = screen.environment
            view.action = { reads.append("read") }
            view.id = AnyHashable("first")
            let window = CovM2Window(contentRect: NSRect(x: -20_000, y: -20_000, width: 100, height: 100), styleMask: [.borderless],
                                     backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView?.addSubview(view)
            for state in hidden {
                screen.state = state
                #expect(await screen.waitForLooks())
                #expect(reads.isEmpty, "\(state)")
            }
            screen.state = ScreenState()
            #expect(await waitUntil { reads.count == 1 })
            view.id = AnyHashable("first")
            try? await Task.sleep(for: .milliseconds(600))
            #expect(reads.count == 1, "the same message is read once")
            view.id = AnyHashable("second")
            #expect(await waitUntil { reads.count == 2 })
            // A message whose window closed before it was readable stays unread.
            screen.state = ScreenState(windowIsVisible: false)
            view.id = AnyHashable("third")
            #expect(await screen.waitForLooks(1))
            view.removeFromSuperview()
            screen.state = ScreenState()
            try? await Task.sleep(for: .milliseconds(600))
            #expect(reads.count == 2)
        }

        // MARK: Send sheet

        private func sendModel(_ engine: StoppingEngine, updates: [TransferProgress]? = nil) async throws -> SendModel {
            let fixture = try await Fixture.make()
            let base = fixture.services
            var transfers = StoppingTransfers(base: base.transfers, engine: engine)
            if let updates { transfers.updates = updates }
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                          balances: base.balances, prices: base.prices, transfers: transfers, activity: base.activity)
            let model = SendModel(wallet: fixture.wallet, rows: fixture.rows, initialAssetID: PreviewCatalog.dot.id, fiat: .usd,
                                  services: services, locale: Locale(identifier: "en_US"), debounce: .zero)
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "5"
            await model.review()
            try #require(model.stage == .review)
            return model
        }

        private func approve(_ model: SendModel) async {
            model.approvalPassword = PreviewWalletServices.samplePassword
            await model.approveWithPassword()
        }

        @Test(arguments: [TransferReceipt.Message.reachedNetwork, .unverified, .replaceable])
        func theSendSheetGoesOnOnlyAfterTheMessageWasRead(_ message: TransferReceipt.Message) async throws {
            let notice = EarlierTransferNotice.example(.told(message), hash: earlier, on: PreviewCatalog.dot.chainID)
            let engine = StoppingEngine(notice), screen = TestScreen()
            let model = try await sendModel(engine)
            await approve(model)
            #expect(model.stage == .review && model.earlierTransfer?.notice == notice)
            #expect(model.approvalError == nil && model.approvalPassword.isEmpty)

            let host = CovM2Host(SendSheet(model: model) {}.environment(\.screenState, screen.environment), size: CGSize(width: 540, height: 640))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment(notice.summary.components(separatedBy: ". ")[0]) && $0.elements.contains { $0.value == earlier } })
            #expect(host.tree.button("Copy Hash") != nil)
            for state in hidden {
                screen.state = state
                #expect(await screen.waitForLooks(2))
            }
            #expect(await engine.read.isEmpty, "behind another app, in the Dock or on a locked screen")
            await approve(model)
            #expect(await engine.submissions == 0)
            #expect(model.earlierTransfer?.notice == notice, "told again: nobody read it")

            let preparations = await engine.preparations
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.isEmpty { await host.settle(1) }
            #expect(await engine.read == notice.receipts)
            if message == .replaceable {
                // The next transfer takes the earlier one's place: its fee is a new one.
                for _ in 0..<400 where await engine.preparations == preparations { await host.settle(1) }
                #expect(await engine.preparations > preparations)
                #expect(await waitUntil { !model.isPreparing })
            }
            #expect(model.earlierTransfer?.notice == notice, "the message stays until the user approves again")
            await approve(model)
            #expect(await engine.submissions == 1)
            #expect(model.stage == .progress && model.earlierTransfer == nil)
        }

        @Test func anUnsettledPaymentStopsTheSendSheetEveryTime() async throws {
            let notice = EarlierTransferNotice.example(.mayStillLand, hash: earlier, on: PreviewCatalog.dot.chainID)
            let engine = StoppingEngine(notice), screen = TestScreen()
            screen.state = ScreenState()
            let model = try await sendModel(engine)
            await approve(model)
            let host = CovM2Host(SendSheet(model: model) {}.environment(\.screenState, screen.environment), size: CGSize(width: 540, height: 640))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("may still go through, so this one was not sent") })
            for _ in 0..<3 {
                await approve(model)
                await host.settle()
                #expect(model.earlierTransfer?.notice == notice)
            }
            #expect(await engine.read.isEmpty)
            #expect(await engine.submissions == 0)
        }

        @Test func theHashOfASentTransferIsReadInTheSheetAndNotBefore() async throws {
            let engine = StoppingEngine(nil), screen = TestScreen()
            let model = try await sendModel(engine)
            await approve(model)
            #expect(model.stage == .progress && model.transactionHash == "0xnew")
            let host = CovM2Host(SendSheet(model: model) {}.environment(\.screenState, screen.environment), size: CGSize(width: 540, height: 640))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Done") != nil })
            #expect(await screen.waitForLooks())
            #expect(await engine.read.isEmpty)
            screen.state = ScreenState()
            let receipt = TransferReceipt(chainID: PreviewCatalog.dot.chainID, hash: "0xnew", message: .sent)
            for _ in 0..<400 where await engine.read.isEmpty { await host.settle(1) }
            #expect(await engine.read == [receipt])
            #expect(model.sentReceipt == receipt)

            let failed = try await sendModel(StoppingEngine(nil), updates: [.signed, .broadcast(hash: "0xnew", explorerURL: nil), .failed(reason: "No")])
            await approve(failed)
            #expect(failed.sentReceipt == nil, "a failed transfer is not a sent one")
        }

        // MARK: Polkaswap

        @Test func aSwapGoesOnOnlyAfterTheMessageWasRead() async throws {
            let notice = EarlierTransferNotice.example(.told(.unverified), hash: earlier, on: .soraMainnet)
            let engine = StoppingEngine(notice), screen = TestScreen()
            let base = PreviewWalletServices.make(scenario: .init(latency: .none, biometrics: .enabled))
            let services = WalletServices(
                vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes, balances: base.balances, prices: base.prices,
                transfers: StoppingTransfers(base: base.transfers, engine: engine), activity: base.activity, polkaswap: StoppingSwaps(engine: engine)
            )
            let (app, _) = try await CovM1Make.startedApp(services: services)
            let model = try #require(app.polkaswap)
            await model.loadAssets()
            try #require(await waitUntil { model.assets.count >= 2 })
            model.amountText = "1"
            model.requestQuote()
            try #require(await waitUntil { model.stage == .review })
            let first = try #require(model.quote)
            let view = PolkaswapView(model: model, availableInput: nil, openExplorer: { _ in }).environment(\.screenState, screen.environment)
            let host = CovM2Host(view, size: CGSize(width: 640, height: 640))
            defer { host.close() }
            for _ in 0..<2 {
                model.approveWithBiometrics()
                #expect(await waitUntil { model.earlierTransfer?.notice == notice && model.stage == .review })
                #expect(model.quote?.id != first.id, "a stopped quote is never approved again")
                #expect(await host.waitFor { $0.elements.contains { $0.value == earlier } })
                #expect(await screen.waitForLooks())
                #expect(await engine.read.isEmpty)
            }
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.isEmpty { await host.settle(1) }
            #expect(await engine.read == notice.receipts)
            screen.state = ScreenState(windowIsVisible: false)
            model.approveWithBiometrics()
            #expect(await waitUntil { model.isFinished })
            #expect(await engine.submissions == 1)
            #expect(model.earlierTransfer == nil && model.hash == "0xnew")
            #expect(await host.waitFor { $0.elements.contains { $0.value == "0xnew" } })
            #expect(await screen.waitForLooks())
            #expect(await engine.read == notice.receipts, "the swap's own hash was not read yet")
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.count == 1 { await host.settle(1) }
            #expect(await engine.read.last == .init(chainID: .soraMainnet, hash: "0xnew", message: .sent))
        }

        // MARK: Websites

        @Test(arguments: ["eth_sendTransaction", "eth_signTransaction", "solana_signAndSendTransaction", "solana_signTransaction"])
        func aWebsiteRequestStaysOpenUntilTheMessageWasRead(_ method: String) async throws {
            let isSolana = method.hasPrefix("solana"), sends = method.contains("end")
            let chain = isSolana ? ChainID.solanaMainnet : ChainID("eip155:1")
            let notice = EarlierTransferNotice.example(.told(.unverified), hash: earlier, on: chain)
            let engine = StoppingEngine(notice), screen = TestScreen()
            let sites = try await TestWebsites(StoppingWebsites(engine: engine))
            let model = sites.connections
            let prompt = try #require(try await sites.request(method))
            let view = WebsiteConnectionsView(app: sites.app).environment(\.staticRendering, true).environment(\.screenState, screen.environment)
            let host = CovM2Host(view, size: CGSize(width: 640, height: 640))
            defer { host.close() }
            for _ in 0..<2 {
                await sites.approve(prompt)
                #expect(model.earlierTransfer?.notice == notice)
                #expect(model.prompts == [prompt], "the request stays open")
                #expect(sites.relay.answers.isEmpty, "the website hears nothing about it")
                #expect(await host.waitFor { $0.elements.contains { $0.value == earlier } })
                #expect(await screen.waitForLooks())
                #expect(await engine.read.isEmpty)
            }
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.isEmpty { await host.settle(1) }
            #expect(await engine.read == notice.receipts)
            screen.state = ScreenState(windowIsVisible: false)
            await sites.approve(prompt)
            #expect(await engine.submissions == 1)
            #expect(model.prompts.isEmpty && model.earlierTransfer == nil && sites.relay.answers.count == 1)
            await sites.approve(prompt)
            #expect(await engine.submissions == 1, "an answered request cannot be approved again")

            // The hash of what was sent is a message too.
            let hash = isSolana ? "new" : "0xnew"
            #expect(model.submitted.receipts == (sends ? [.init(chainID: chain, hash: hash, message: .sent)] : []))
            guard sends else { return }
            #expect(await host.waitFor { $0.elements.contains { $0.value == hash } })
            #expect(await screen.waitForLooks())
            #expect(await engine.read == notice.receipts)
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.count == 1 { await host.settle(1) }
            #expect(await engine.read.last == model.submitted.receipts.first)
        }

        @Test func aReplacingEthereumRequestIsPreparedAgain() async throws {
            let notice = EarlierTransferNotice.example(.told(.replaceable), hash: earlier, on: ChainID("eip155:1"))
            let engine = StoppingEngine(notice)
            let sites = try await TestWebsites(StoppingWebsites(engine: engine))
            let first = try #require(try await sites.request("eth_sendTransaction"))
            await sites.approve(first)
            await sites.connections.acknowledge(notice.receipts)
            #expect(await waitUntil { sites.connections.prompts.first.map { $0 != first } == true })
            #expect(sites.relay.answers.isEmpty)
            let second = try #require(sites.connections.prompts.first)
            guard case let .sign(_, _, _, _, .ethereumTransaction(review, _)) = second else { return #expect(Bool(false), "a transaction") }
            #expect(review.nonce == "2", "the request was read from the network again")
            await sites.approve(second)
            #expect(await engine.submissions == 1)
        }

        @Test func aTONRequestStaysOpenUntilTheMessageWasRead() async throws {
            let notice = EarlierTransferNotice.example(.told(.unverified), hash: earlier, on: TonNetwork.mainnet.chainID)
            let engine = StoppingEngine(notice), screen = TestScreen()
            let sites = try await TestWebsites(StoppingWebsites(engine: engine))
            let model = sites.ton
            try await sites.bridge.request(1)
            #expect(await waitUntil { model.transferReview != nil })
            let view = WebsiteConnectionsView(app: sites.app).environment(\.staticRendering, true).environment(\.screenState, screen.environment)
            let host = CovM2Host(view, size: CGSize(width: 640, height: 640))
            defer { host.close() }
            for _ in 0..<2 {
                model.sendTransaction(.password("fixture"))
                #expect(await waitUntil { model.earlierTransfer?.notice == notice && !model.busy })
                #expect(model.transaction != nil && model.failure == nil)
                #expect(await host.waitFor { $0.elements.contains { $0.value == earlier } })
                #expect(await screen.waitForLooks())
                #expect(await engine.read.isEmpty)
            }
            #expect(await sites.bridge.replies.isEmpty)
            screen.state = ScreenState()
            for _ in 0..<400 where await engine.read.isEmpty { await host.settle(1) }
            #expect(await engine.read == notice.receipts)
            model.sendTransaction(.password("fixture"))
            #expect(await waitUntil { model.transaction == nil && !model.busy })
            #expect(await engine.submissions == 1)
            #expect(model.submitted.receipts == [.init(chainID: TonNetwork.mainnet.chainID, hash: "new", message: .sent)])
            let replies = await sites.bridge.replies
            #expect(replies.count == 1)
            #expect(replies.first.map { String(decoding: $0, as: UTF8.self) }?.contains(#""result":"AQ=="#) == true)
            for _ in 0..<400 where await engine.read.count == 1 { await host.settle(1) }
            #expect(await engine.read.last == model.submitted.receipts.first)
        }

        /// Every hash that was not read stays in the list; read ones make room for the next.
        @Test func submittedHashesStayUntilTheyWereRead() {
            var submitted = SubmittedTransfers()
            submitted.add("a", on: .solanaMainnet)
            submitted.add("b", on: .solanaMainnet)
            #expect(submitted.receipts.map(\.hash) == ["a", "b"])
            submitted.markRead([submitted.receipts[0]])
            #expect(submitted.receipts.count == 2, "a message does not vanish while it is read")
            submitted.add("c", on: .solanaMainnet)
            #expect(submitted.receipts.map(\.hash) == ["b", "c"])
        }
    }
}
