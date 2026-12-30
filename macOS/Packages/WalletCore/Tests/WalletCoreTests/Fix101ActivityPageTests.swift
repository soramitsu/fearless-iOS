import Foundation
import Testing
@testable import WalletCore

@Suite("Fix 1.0.1: Activity page")
struct Fix101ActivityPageTests {
    @Test func networksWithoutAFeedAreKeptApartFromFailures() {
        let polkadot: ChainID = "polkadot", ethereum: ChainID = "eip155:1"
        let cursor = ActivityCursor(state: Data("next".utf8))
        // Callers written before 1.0.1 still compile and name no such network.
        let old = ActivityPage(items: [], unavailable: [polkadot: "Down"], nextCursor: cursor)
        #expect(old.localOnly.isEmpty)
        #expect(old.nextCursor == cursor)
        let page = ActivityPage(items: [], unavailable: [polkadot: "Down"], localOnly: [ethereum], nextCursor: cursor)
        #expect(page.localOnly == [ethereum])
        #expect(page.unavailable == [polkadot: "Down"])
        #expect(page != old)
    }
}
