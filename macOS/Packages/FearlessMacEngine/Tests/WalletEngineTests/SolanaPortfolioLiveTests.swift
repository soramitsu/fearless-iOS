import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaPortfolioLiveTests: XCTestCase {
    func testReadOnlyMainnetCatalogBalances() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FEARLESS_LIVE_SOLANA"] == "1",
            "Reading the public Solana example account is opt-in."
        )
        // Public example from https://solana.com/docs/rpc/http/gettokenaccountsbyowner
        let owner = "4kg8oh3jdNtn7j2wcS7TrUua31AgbLzDVkBZgTAe44aF"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let store = EngineStore(configuration: .init(
            storageDirectory: root, keychainService: root.lastPathComponent, urlSession: session
        ))
        let network = NetworkServices(store: store, session: session, tracking: .init(
            evmDeadline: 2, substrateDeadline: 2, firstDelay: 0.01, maximumDelay: 0.03
        ))
        let assets = await Catalog().assets().filter { $0.chainID == .solanaMainnet }
        XCTAssertTrue(Set(assets.map(\.symbol)).isSuperset(of: ["SOL", "USDC", "USDT"]))
        for asset in assets {
            let balance = try await network.funds(asset.id, address: owner)
            XCTAssertLessThanOrEqual(balance.transferable, balance.free)
            XCTAssertLessThanOrEqual(balance.free, balance.total)
            if !balance.exists { XCTAssertEqual(balance.total, 0) }
            print("Solana public account \(asset.symbol) raw units \(balance.total)")
        }
    }
}
