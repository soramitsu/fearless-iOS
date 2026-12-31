import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

private let btc = AssetID.native("bitcoin:mainnet")

/// Only the asset page receives these Bitcoin pages. The main Activity feed stays empty.
private actor BitcoinAssetFeed: ActivityServicing {
    var newest = ActivityPage(items: [])
    var older = ActivityPage(items: [])

    func setPages(_ newest: ActivityPage, older: ActivityPage = ActivityPage(items: [])) {
        self.newest = newest
        self.older = older
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        guard walletID == PreviewSampleData.mainWalletID, assets == [btc] else { return ActivityPage(items: []) }
        return cursor == nil ? newest : older
    }
}

extension CovM1Tests {
    @MainActor
    @Suite("Bitcoin asset transaction history")
    struct BitcoinAssetHistoryTests {
        let asset = Asset(id: btc, symbol: "BTC", name: "Bitcoin", decimals: 8, kind: .native)
        let chain = Chain(id: btc.chainID, name: "Bitcoin", ecosystem: .bitcoin, isTestnet: false, nativeAssetID: btc)

        private func entry(_ direction: ActivityDirection, status: ActivityStatus) throws -> ActivityItem {
            ActivityItem(id: direction.rawValue, walletID: PreviewSampleData.mainWalletID, assetID: btc,
                         direction: direction, counterparty: nil, amount: try #require(TokenAmount(units: "1", decimals: 8)),
                         fee: nil, timestamp: Date(timeIntervalSince1970: direction == .incoming ? 2000 : 1000), status: status,
                         hash: nil, explorerURL: nil)
        }

        private func inspector(_ app: AppModel, hidden: Bool = false) -> CovM1Window {
            let row = AssetRow(asset: asset, chain: chain, balance: .loading, price: nil)
            return CovM1Window(AssetInspector(app: app, row: row)
                .environment(\.balancesHidden, hidden)
                .environment(\.locale, Locale(identifier: "en_US")),
                size: CGSize(width: 296, height: 1024))
        }

        @Test func assetInspectorShowsAndPagesBitcoinHistoryAndRefreshesItsStatus() async throws {
            let history = BitcoinAssetFeed()
            var received = try entry(.incoming, status: .pending)
            let sent = try entry(.outgoing, status: .success)
            let cursor = ActivityCursor(state: Data([1]))
            await history.setPages(ActivityPage(items: [received], nextCursor: cursor), older: ActivityPage(items: [sent]))
            let (app, _) = try await CovM1Make.unlockedApp(services: CovM1Make.services(activity: { _ in history }))
            let window = inspector(app)
            defer { window.close() }
            #expect(await window.waitFor("0.00000001 BTC"))
            #expect(window.contains("Transaction History") && window.contains("Received") && window.contains("Pending"))
            #expect(await window.press("Load Older"))
            #expect(await window.waitFor("Sent"))
            #expect(window.snapshot().button("Load Older") == nil)

            received.status = .success
            await history.setPages(ActivityPage(items: [received]))
            await app.refresh()
            #expect(await window.settle { window.contains("Confirmed") && !window.contains("Pending") && !window.contains("Sent") })
            #expect(app.activity.items.isEmpty)
        }

        @Test func retryDistinguishesUnavailableFromEmptyAndHonorsHiddenBalances() async throws {
            let history = BitcoinAssetFeed()
            await history.setPages(ActivityPage(items: [], unavailable: [chain.id: "Bitcoin history is offline."]))
            let (app, _) = try await CovM1Make.unlockedApp(services: CovM1Make.services(activity: { _ in history }))
            let window = inspector(app, hidden: true)
            defer { window.close() }
            #expect(await window.waitFor("Bitcoin history is offline."))
            #expect(!window.contains("No Bitcoin transactions yet."))
            await history.setPages(ActivityPage(items: []))
            #expect(await window.press("Retry"))
            #expect(await window.waitFor("No Bitcoin transactions yet."))

            await history.setPages(ActivityPage(items: [try entry(.selfTransfer, status: .success)]))
            await app.refresh()
            #expect(await window.waitFor("To Self"))
            #expect(window.contains("Amount hidden") && !window.contains("0.00000001"))
        }
    }
}
