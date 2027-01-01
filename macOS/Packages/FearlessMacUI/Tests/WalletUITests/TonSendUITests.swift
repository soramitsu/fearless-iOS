import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

private enum Ton {
    static let chain = Chain(id: TonNetwork.mainnet.chainID, name: "TON", ecosystem: .ton, isTestnet: false, nativeAssetID: .native(TonNetwork.mainnet.chainID))
    static let coin = Asset(id: .native(chain.id), symbol: "TON", name: "Toncoin", decimals: 9, kind: .native)
    static let master = "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe"
    static let friendly = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs"
    static let usdt = Asset(id: AssetID(chainID: chain.id, key: "jetton:" + master), symbol: "USD₮", name: "Tether USD", decimals: 6, kind: .jetton(master: master))
    static let exchange = "UQASEhISEhISEhISEhISEhISEhISEhISEhISEhISEhISErwX"
}

/// Answers like the engine: the exchange needs a comment, and a token transfer carries TON.
private struct TonTransfers: TransferServicing {
    let requests: Requests
    func validateRecipient(_ address: String, on _: ChainID) async -> RecipientValidation {
        address.isEmpty ? .empty : address == Ton.exchange ? .valid(normalized: address) : .invalid(reason: "Enter a valid TON address.")
    }

    func prepare(_ request: TransferRequest) async -> TransferPreparation {
        requests.add(request)
        let token = !request.assetID.isNative
        var fee = FeeEstimate(assetID: Ton.coin.id, amount: amount("0.0024", 9))
        if token { fee.attached = amount("0.1", 9) }
        var result = TransferPreparation(request: request, fee: fee, issues: [], maxSendable: amount("12", request.amount.decimals))
        if request.comment == nil { result.issues.append(.comment("This recipient needs a comment (memo). Without it the payment can be lost.")) }
        if request.amount.isZero { result.issues.append(.amountIsZero) }
        return result
    }

    func submit(_: TransferRequest, approval _: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> { throw WalletError.unsupportedChain }
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [TransferRequest] = []
    func add(_ request: TransferRequest) { lock.withLock { log.append(request) } }
    var last: TransferRequest? { lock.withLock { log.last } }
}

extension CovM2 {
    /// Comments and TON tokens in the send sheet and in Activity.
    @MainActor
    @Suite struct TonSendTests {
        private func model(_ asset: Asset, _ requests: Requests = Requests()) async throws -> SendModel {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes, balances: base.balances,
                                          prices: base.prices, transfers: TonTransfers(requests: requests), activity: base.activity)
            let wallet = try #require(try await base.wallets.wallets().first { $0.id == PreviewSampleData.mainWalletID })
            let rows = [Ton.coin, Ton.usdt].map { asset in
                AssetRow(asset: asset, chain: Ton.chain, balance: .loaded(AssetBalance(
                    assetID: asset.id, total: amount("12", asset.decimals), transferable: amount("12", asset.decimals), locked: .zero(decimals: asset.decimals))))
            }
            return SendModel(wallet: wallet, rows: rows, initialAssetID: asset.id, fiat: .usd, services: services, locale: Locale(identifier: "en_US"), debounce: .zero)
        }

        @Test func anExchangeAsksForItsCommentBeforeTheReview() async throws {
            let requests = Requests(), model = try await model(Ton.coin, requests)
            model.recipientText = Ton.exchange
            model.amountText = "1.5"
            await model.review()
            #expect(model.stage != .review)
            #expect(model.commentMessage?.text.contains("needs a comment") == true)
            let sheet = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 760))
            defer { sheet.close() }
            // The field is named "Comment"; the title above it is hidden from assistive clients, as for every field.
            #expect(await sheet.waitFor { $0.has("Comment") && $0.hasFragment("needs a comment") })
            try await WebsiteGalleryTests.capture(SendSheet(model: model) {}, state: "ton-comment-needed", height: 760)
            model.commentText = "  104857 "
            await model.review()
            #expect(model.stage == .review)
            #expect(requests.last?.comment == "104857")
            #expect(await sheet.waitFor { $0.hasFragment("104857") && $0.hasFragment("Network fee") })
            #expect(!sheet.tree.hasFragment("goes with the transfer"))
            try await WebsiteGalleryTests.capture(SendSheet(model: model) {}, state: "ton-review", height: 860)
        }

        @Test func aTokenTransferSaysWhatItCarriesAndThatTheRestReturns() async throws {
            let model = try await model(Ton.usdt)
            model.recipientText = Ton.exchange
            model.commentText = "104857"
            model.amountText = "2.5"
            await model.review()
            #expect(model.stage == .review)
            #expect(model.attachedText == "0.1 TON")
            #expect(model.feeText == "0.0024 TON")
            let sheet = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 760))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.hasFragment("0.1 TON goes with the transfer. What is not used comes back.") })
            try await WebsiteGalleryTests.capture(SendSheet(model: model) {}, state: "jetton-review", height: 900)
        }

        @Test func otherNetworksHaveNoCommentAndNeverSendOne() async throws {
            let fixture = try await Fixture.make(), send = fixture.sendModel()
            send.commentText = "104857"
            send.recipientText = PreviewSampleData.sampleRecipientPolkadot
            send.amountText = "1"
            await send.review()
            #expect(!send.takesComment)
            #expect(send.preparation != nil && send.preparation?.request.comment == nil)
        }

        @Test func missingTONForATokenIsExplained() {
            let issue = TransferIssue.insufficientBalanceForFee(fee: amount("0.055", 9))
            let token = TransferIssueText.message(for: issue, asset: Ton.usdt, feeSymbol: "TON", chain: Ton.chain, locale: Locale(identifier: "en_US"))
            #expect(token.text == "Sending USD₮ needs 0.055 TON in this wallet. Most of it comes back.")
            let coin = TransferIssueText.message(for: issue, asset: Ton.coin, feeSymbol: "TON", chain: Ton.chain, locale: Locale(identifier: "en_US"))
            #expect(coin.text == "Not enough TON for the network fee of 0.055 TON.")
        }

        private func activity(_ direction: ActivityDirection, _ units: String, comment: String? = nil, title: String? = nil) -> ActivityRow {
            var item = ActivityItem(id: UUID().uuidString, walletID: PreviewSampleData.mainWalletID, assetID: Ton.coin.id, direction: direction, counterparty: Ton.exchange,
                                    amount: amount(units, 9), fee: nil, timestamp: Date(timeIntervalSince1970: 1_798_700_000), status: .success, hash: "ab", explorerURL: nil)
            item.comment = comment
            item.title = title
            return ActivityRow(item: item, asset: Ton.coin, chain: Ton.chain)
        }

        @Test func activityShowsCommentsAndWarnsAboutThoseOfOthers() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let received = activity(.incoming, "1", comment: "Claim at example.com")
            #expect(received.matches("example.com"))
            // Selectable text is an AppKit view that the tree leaves out, so it is counted and the capture shows it.
            func selectable(_ view: NSView) -> Int {
                view.subviews.reduce(String(describing: type(of: view)).contains("TextInteraction") ? 1 : 0) { $0 + selectable($1) }
            }
            let plain = CovM1Window(ActivityInspector(app: app, row: activity(.incoming, "1")), size: CGSize(width: 340, height: 900))
            defer { plain.close() }
            await plain.pump(0.1)
            #expect(plain.contains("Transaction") && !plain.contains("Comment"))
            for (row, warns) in [(received, true), (activity(.outgoing, "1", comment: "104857"), false)] {
                let view = CovM1Window(ActivityInspector(app: app, row: row), size: CGSize(width: 340, height: 900))
                defer { view.close() }
                await view.pump(0.1)
                #expect(view.contains("Comment"))
                #expect(selectable(view.host) == selectable(plain.host) + 1, "the comment is selectable text")
                #expect(view.contains("Do not follow links") == warns)
                try await WebsiteGalleryTests.capture(ActivityInspector(app: app, row: row), state: warns ? "ton-received" : "ton-sent", height: 760)
            }
            #expect(activity(.incoming, "1", title: "Reported spam").typeName == "Reported spam")
            #expect(activity(.outgoing, "1", title: "Contract interaction").typeName == "Contract interaction")
            #expect(activity(.outgoing, "1").typeName == "Sent")
        }

        @Test func tokensAreFoundByTheAddressThatExplorersShow() async throws {
            #expect(TonNetwork.mainnet.contractAddress(Ton.master) == Ton.friendly)
            #expect(TonNetwork.mainnet.contractAddress("nonsense") == "nonsense")
            let row = AssetRow(asset: Ton.usdt, chain: Ton.chain, balance: .loading)
            #expect(row.matches(Ton.friendly))
            #expect(row.matches("b113a994"))
            #expect(!row.matches("EQAnother"))
            let (app, _) = try await CovM1Make.unlockedApp()
            let view = CovM1Window(AssetInspector(app: app, row: row), size: CGSize(width: 340, height: 1200))
            defer { view.close() }
            await view.pump(0.1)
            #expect(view.contains("TON token (jetton)"))
        }

        @Test func receivingNamesTonTokens() async throws {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes, balances: base.balances,
                                          prices: base.prices, transfers: base.transfers, activity: base.activity, heldTokens: NoTokens())
            let wallet = try #require(try await base.wallets.wallets().first { $0.id == PreviewSampleData.mainWalletID })
            let model = ReceiveModel(wallet: wallet, chains: [Ton.chain], assets: [Ton.coin, Ton.usdt], initialChainID: Ton.chain.id, services: services)
            #expect(model.warning == "Send only TON and TON tokens (jettons) on the TON network to this address. Anything sent from another network may be lost.")
        }
    }
}

private struct NoTokens: HeldTokenServicing {
    var heldTokenChains: Set<ChainID> { [Ton.chain.id] }
    func heldTokens(of _: WalletID, on _: ChainID) async -> HeldTokens { HeldTokens(assets: [], balances: [:], problem: nil) }
}
